module Market
  # Atomically cancels an active listing owned by the seller, returns any remaining
  # quantity to their stash, refunds the remaining listing fee minus a flat
  # percentage cancellation fee, and publishes a `listing_cancelled` Redis event.
  class CancelListingService
    include Market::Errors

    CANCELLATION_FEE_RATE = 0.20

    Result = Struct.new(:listing, :cancelled_quantity, :cancellation_fee, :fee_refund, keyword_init: true)

    def self.call(listing_id:, seller:)
      new(listing_id: listing_id, seller: seller).call
    end

    def initialize(listing_id:, seller:)
      @listing_id = listing_id
      @seller = seller
    end

    def call
      listing = nil
      cancelled_quantity = 0
      cancellation_fee = 0
      fee_refund = 0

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
          raise ForbiddenError, "You can only cancel your own listings"
        end

        locked_seller = User.lock("FOR UPDATE").find(@seller.id)

        cancelled_quantity = listing.quantity
        already_recorded_fee = listing.transactions.sum(:fee_paid)
        remaining_fee = [ listing.fee_paid - already_recorded_fee, 0 ].max

        cancellation_fee = (remaining_fee * CANCELLATION_FEE_RATE).round
        fee_refund = remaining_fee - cancellation_fee

        # Return remaining items to seller's stash
        seller_stack = StashItem.lock("FOR UPDATE").find_or_initialize_by(
          user_id: locked_seller.id,
          item_id: listing.item_id,
          found_in_raid: true
        )
        seller_stack.quantity = (seller_stack.quantity || 0) + cancelled_quantity
        seller_stack.save!

        # Refund remaining fee minus the flat percentage cancellation fee
        locked_seller.update!(roubles: locked_seller.roubles + fee_refund) if fee_refund.positive?

        listing.update!(
          status: :cancelled,
          quantity: 0,
          fee_paid: already_recorded_fee + cancellation_fee
        )
      end

      EventPublisher.publish_listing_cancelled(
        listing,
        cancelled_quantity: cancelled_quantity,
        cancellation_fee: cancellation_fee,
        fee_refund: fee_refund
      )

      Result.new(
        listing: listing,
        cancelled_quantity: cancelled_quantity,
        cancellation_fee: cancellation_fee,
        fee_refund: fee_refund
      )
    end
  end
end
