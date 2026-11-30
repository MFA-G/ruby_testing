module Market
  # Atomically executes a Flea Market purchase with PostgreSQL row-level locking
  # (`SELECT ... FOR UPDATE`) so two concurrent buyers/snipers can never double-buy
  # the same listing, and locks buyer/seller in deterministic ID order to prevent deadlocks.
  class PurchaseListingService
    include Market::Errors

    def self.call(listing_id:, buyer:, quantity: nil)
      new(listing_id: listing_id, buyer: buyer, quantity: quantity).call
    end

    def initialize(listing_id:, buyer:, quantity:)
      @listing_id = listing_id
      @buyer = buyer
      @requested_quantity = quantity.nil? ? nil : quantity.to_i
    end

    def call
      transaction_record = nil
      listing = nil

      ActiveRecord::Base.transaction do
        # 1. Pessimistic row-level lock on the listing: competing buyers block here
        #    until this transaction commits or rolls back.
        listing = Listing.lock("FOR UPDATE").find(@listing_id)

        if listing.active? && listing.expires_at <= Time.current
          listing.update!(status: :expired)
          raise ListingUnavailableError, "Listing ##{listing.id} has expired"
        end

        unless listing.active? && listing.quantity.positive?
          raise ListingUnavailableError, "Listing ##{listing.id} is no longer available"
        end

        if listing.seller_id == @buyer.id
          raise SelfPurchaseError, "You cannot purchase your own listing"
        end

        buy_qty = @requested_quantity.nil? ? listing.quantity : @requested_quantity
        raise ValidationError, "quantity must be greater than 0" unless buy_qty.positive?

        if buy_qty > listing.quantity
          raise InsufficientStockError, "Requested #{buy_qty}, but only #{listing.quantity} available"
        end

        # 2. Lock buyer and seller in ascending ID order to eliminate deadlocks
        #    when two traders buy from each other simultaneously.
        locked_users = User.where(id: [ @buyer.id, listing.seller_id ].sort)
                           .order(:id)
                           .lock("FOR UPDATE")
                           .index_by(&:id)

        locked_buyer  = locked_users.fetch(@buyer.id)
        locked_seller = locked_users.fetch(listing.seller_id)

        total_price = listing.price_per_unit * buy_qty
        if locked_buyer.roubles < total_price
          raise InsufficientFundsError, "Insufficient roubles (need #{total_price}, have #{locked_buyer.roubles})"
        end

        # 3. Transfer currency and award seller flea market reputation
        rep_gain = [ (total_price / 5_000_000.0).round(2), 0.01 ].max
        locked_buyer.update!(roubles: locked_buyer.roubles - total_price)
        locked_seller.update!(
          roubles: locked_seller.roubles + total_price,
          trader_reputation: locked_seller.trader_reputation + rep_gain
        )

        # 4. Update listing stock & status
        quantity_before = listing.quantity
        remaining_qty = quantity_before - buy_qty
        listing.update!(
          quantity: remaining_qty,
          status: remaining_qty.zero? ? :sold : :active
        )

        # 5. Deliver purchased items to buyer's stash (non-FIR, just like Tarkov Flea Market)
        buyer_stack = StashItem.lock("FOR UPDATE").find_or_initialize_by(
          user_id: locked_buyer.id,
          item_id: listing.item_id,
          found_in_raid: false
        )
        buyer_stack.quantity = (buyer_stack.quantity || 0) + buy_qty
        buyer_stack.save!

        # 6. Record immutable transaction audit log (exact fee split across partial buys)
        already_recorded_fee = listing.transactions.sum(:fee_paid)
        remaining_fee = [ listing.fee_paid - already_recorded_fee, 0 ].max
        proportional_fee =
          if remaining_qty.zero?
            remaining_fee
          else
            ((remaining_fee.to_f * buy_qty) / quantity_before).round
          end

        transaction_record = Transaction.create!(
          listing: listing,
          buyer: locked_buyer,
          seller: locked_seller,
          quantity: buy_qty,
          total_price: total_price,
          fee_paid: proportional_fee
        )
      end

      # Publish to Redis ONLY after PostgreSQL commits the transaction
      EventPublisher.publish_listing_sold(transaction_record, listing)
      transaction_record
    end
  end
end
