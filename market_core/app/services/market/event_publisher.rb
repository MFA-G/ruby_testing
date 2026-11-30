module Market
  # Publishes real-time market events to Redis Pub/Sub channels consumed by
  # the Go Bot Engine (Snipers) and WebSocket Hub.
  class EventPublisher
    CHANNEL_LISTING_CREATED = "listing_created"
    CHANNEL_LISTING_SOLD    = "listing_sold"

    def self.publish_listing_created(listing)
      payload = {
        event: "NEW_LISTING",
        listing_id: listing.id,
        item_id: listing.item_id,
        item_name: listing.item.name,
        category: listing.item.category,
        base_price: listing.item.base_price,
        price_per_unit: listing.price_per_unit,
        quantity: listing.quantity,
        fee_paid: listing.fee_paid,
        seller_id: listing.seller_id,
        seller_username: listing.seller.username,
        expires_at: listing.expires_at.iso8601,
        timestamp: Time.current.iso8601
      }

      publish(CHANNEL_LISTING_CREATED, payload)
    end

    def self.publish_listing_sold(transaction, listing)
      payload = {
        event: "ITEM_SOLD",
        transaction_id: transaction.id,
        listing_id: listing.id,
        item_id: listing.item_id,
        item_name: listing.item.name,
        category: listing.item.category,
        base_price: listing.item.base_price,
        price_per_unit: listing.price_per_unit,
        quantity_sold: transaction.quantity,
        remaining_quantity: listing.quantity,
        listing_status: listing.status,
        total_price: transaction.total_price,
        fee_paid: transaction.fee_paid,
        buyer_id: transaction.buyer_id,
        buyer_username: transaction.buyer.username,
        seller_id: transaction.seller_id,
        seller_username: transaction.seller.username,
        timestamp: transaction.created_at.iso8601
      }

      publish(CHANNEL_LISTING_SOLD, payload)
    end

    def self.publish(channel, payload)
      REDIS_POOL.with do |redis|
        redis.publish(channel, payload.to_json)
      end
    rescue Redis::BaseError => e
      # Never roll back an already-committed financial transaction if Redis hiccups
      Rails.logger.error("[Market::EventPublisher] Failed publishing to #{channel}: #{e.class} - #{e.message}")
      nil
    end
  end
end
