module Market
  # Atomically updates an active listing's price_per_unit and/or quantity,
  # adjusts seller stash stock if quantity changes, and charges or refunds the
  # market fee delta calculated by FeeCalculator.
  class EditListingService
    include Market::Errors

    Result = Struct.new(:listing, :previous_price, :previous_quantity, :fee_delta, keyword_init: true)

    def self.call(listing_id:, seller:, price_per_unit: nil, quantity: nil)
      new(
        listing_id: listing_id,
        seller: seller,
        price_per_unit: price_per_unit,
        quantity: quantity
      ).call
    end

    def initialize(listing_id:, seller:, price_per_unit:, quantity:)
      @listing_id = listing_id
      @seller = seller
      @price_per_unit = price_per_unit.nil? ? nil : price_per_unit.to_i
      @quantity = quantity.nil? ? nil : quantity.to_i
    end

    def call
      raise ValidationError, "At least one of price_per_unit or quantity must be provided" if @price_per_unit.nil? && @quantity.nil?
      raise ValidationError, "price_per_unit must be greater than 0" if !@price_per_unit.nil? && !@price_per_unit.positive?
      raise ValidationError, "quantity must be greater than 0" if !@quantity.nil? && !@quantity.positive?

      listing = nil
      previous_price = nil
      previous_quantity = nil
      fee_delta = 0

      ActiveRecord::Base.transaction do
        listing = Listing.lock("FOR UPDATE").find(@listing_id)

        if listing.active? && listing.expires_at <= Time.current
          listing.update!(status: :expired)
          raise ListingUnavailableError, "Listing ##{listing.id} has expired"
        end

        unless listing.active? && listing.quantity.positive?
          raise ListingUnavailableError, "Listing ##{listing.id} is no longer active"
        end

        if listing.seller_id != @seller.id
          raise ForbiddenError, "You can only edit your own listings"
        end

        locked_seller = User.lock("FOR UPDATE").find(@seller.id)
        item = listing.item

        previous_price = listing.price_per_unit
        previous_quantity = listing.quantity

        new_price = @price_per_unit || previous_price
        new_qty = @quantity || previous_quantity
        qty_delta = new_qty - previous_quantity

        if qty_delta.positive?
          stacks = StashItem.where(user_id: locked_seller.id, item_id: item.id)
                            .where("quantity > 0")
                            .order(found_in_raid: :desc, id: :asc)
                            .lock("FOR UPDATE")
                            .to_a
          available = stacks.sum(&:quantity)
          if available < qty_delta
            raise InsufficientStockError, "Insufficient stock for #{item.name} (have #{available}, need #{qty_delta} more)"
          end

          remaining_to_deduct = qty_delta
          stacks.each do |stack|
            break if remaining_to_deduct.zero?

            deduct = [ stack.quantity, remaining_to_deduct ].min
            stack.update!(quantity: stack.quantity - deduct)
            remaining_to_deduct -= deduct
          end
        elsif qty_delta.negative?
          return_qty = -qty_delta
          seller_stack = StashItem.lock("FOR UPDATE").find_or_initialize_by(
            user_id: locked_seller.id,
            item_id: item.id,
            found_in_raid: true
          )
          seller_stack.quantity = (seller_stack.quantity || 0) + return_qty
          seller_stack.save!
        end

        already_recorded_fee = listing.transactions.sum(:fee_paid)
        old_remaining_fee = [ listing.fee_paid - already_recorded_fee, 0 ].max
        new_remaining_fee = FeeCalculator.calculate(
          base_price: item.base_price,
          price_per_unit: new_price,
          quantity: new_qty,
          trader_reputation: locked_seller.trader_reputation
        )
        fee_delta = new_remaining_fee - old_remaining_fee

        if fee_delta.positive? && locked_seller.roubles < fee_delta
          raise InsufficientFundsError, "Insufficient roubles for additional listing fee (need #{fee_delta}, have #{locked_seller.roubles})"
        end

        locked_seller.update!(roubles: locked_seller.roubles - fee_delta) unless fee_delta.zero?

        listing.update!(
          price_per_unit: new_price,
          quantity: new_qty,
          fee_paid: already_recorded_fee + new_remaining_fee
        )
      end

      EventPublisher.publish_listing_updated(
        listing,
        previous_price: previous_price,
        previous_quantity: previous_quantity,
        fee_delta: fee_delta
      )

      Result.new(
        listing: listing,
        previous_price: previous_price,
        previous_quantity: previous_quantity,
        fee_delta: fee_delta
      )
    end
  end
end
