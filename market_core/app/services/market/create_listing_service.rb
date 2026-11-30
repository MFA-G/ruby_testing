module Market
  # Atomically validates seller inventory, deducts the dynamic Tarkov listing fee,
  # creates an active market listing, and publishes a `listing_created` Redis event.
  class CreateListingService
    include Market::Errors

    DEFAULT_TTL = 24.hours

    def self.call(seller:, item_id:, price_per_unit:, quantity:, found_in_raid: nil, expires_in: DEFAULT_TTL)
      new(
        seller: seller,
        item_id: item_id,
        price_per_unit: price_per_unit,
        quantity: quantity,
        found_in_raid: found_in_raid,
        expires_in: expires_in
      ).call
    end

    def initialize(seller:, item_id:, price_per_unit:, quantity:, found_in_raid:, expires_in:)
      @seller = seller
      @item_id = item_id
      @price_per_unit = price_per_unit.to_i
      @quantity = quantity.to_i
      @found_in_raid = found_in_raid
      @expires_in = expires_in
    end

    def call
      raise ValidationError, "price_per_unit must be greater than 0" unless @price_per_unit.positive?
      raise ValidationError, "quantity must be greater than 0" unless @quantity.positive?

      item = Item.find(@item_id)
      listing = nil

      ActiveRecord::Base.transaction do
        # Lock the seller row first so concurrent listings cannot overspend fees or stock
        locked_seller = User.lock("FOR UPDATE").find(@seller.id)

        stash_scope = StashItem.where(user_id: locked_seller.id, item_id: item.id).where("quantity > 0")
        stash_scope = stash_scope.where(found_in_raid: @found_in_raid) unless @found_in_raid.nil?

        # Prefer Found-in-Raid stacks first if caller didn't specify
        stacks = stash_scope.order(found_in_raid: :desc, id: :asc).lock("FOR UPDATE").to_a
        available = stacks.sum(&:quantity)

        if available < @quantity
          raise InsufficientStockError, "Insufficient stock for #{item.name} (have #{available}, need #{@quantity})"
        end

        fee = FeeCalculator.calculate(
          base_price: item.base_price,
          price_per_unit: @price_per_unit,
          quantity: @quantity,
          trader_reputation: locked_seller.trader_reputation
        )

        if locked_seller.roubles < fee
          raise InsufficientFundsError, "Insufficient roubles for listing fee (need #{fee}, have #{locked_seller.roubles})"
        end

        # Deduct stock across locked stack(s)
        remaining_to_deduct = @quantity
        stacks.each do |stack|
          break if remaining_to_deduct.zero?

          deduct = [ stack.quantity, remaining_to_deduct ].min
          stack.update!(quantity: stack.quantity - deduct)
          remaining_to_deduct -= deduct
        end

        locked_seller.update!(roubles: locked_seller.roubles - fee)

        listing = Listing.create!(
          seller: locked_seller,
          item: item,
          price_per_unit: @price_per_unit,
          quantity: @quantity,
          fee_paid: fee,
          status: :active,
          expires_at: Time.current + @expires_in
        )
      end

      # Publish to Redis ONLY after PostgreSQL commits the transaction
      EventPublisher.publish_listing_created(listing)
      listing
    end
  end
end
