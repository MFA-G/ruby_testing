module Drops
  # Claims 1 or all available free drops for a user (human or bot),
  # adding the rolled Found-in-Raid items directly to their stash.
  class ClaimService
    RARITY_WEIGHTS = {
      "common" => 50,
      "uncommon" => 25,
      "rare" => 15,
      "epic" => 7,
      "legendary" => 3
    }.freeze

    def self.call(user:, count: 1, claim_all: false, now: Time.current)
      claimed_items = []
      status = nil

      ActiveRecord::Base.transaction do
        user.lock!
        SyncService.call(user, now: now, lock: false)

        if user.drops_available <= 0
          raise Market::Errors::ValidationError, "No free drops available to claim"
        end

        claim_count = claim_all ? user.drops_available : count.to_i
        if claim_count < 1
          raise Market::Errors::ValidationError, "Claim count must be at least 1"
        end
        if claim_count > user.drops_available
          raise Market::Errors::ValidationError, "Only #{user.drops_available} drop(s) available"
        end

        items = Item.order(:id).to_a
        raise Market::Errors::ValidationError, "No items available in catalog" if items.empty?

        rolled = Array.new(claim_count) { pick_weighted_item(items) }
        grouped = rolled.tally

        grouped.each do |item, qty|
          stash_item = StashItem.find_or_initialize_by(user: user, item: item, found_in_raid: true)
          stash_item.quantity = (stash_item.quantity || 0) + qty
          stash_item.save!

          claimed_items << {
            item_id: item.id,
            item_name: item.name,
            category: item.category,
            rarity: item.rarity,
            base_price: item.base_price,
            icon_identifier: item.icon_identifier,
            quantity: qty
          }
        end

        was_at_cap = user.drops_available >= SyncService::MAX_DROPS
        user.drops_available -= claim_count
        user.last_drop_granted_at = now if was_at_cap && user.drops_available < SyncService::MAX_DROPS
        user.save!

        status = SyncService.status_for(user, now: now)
      end

      Market::EventPublisher.publish_drop_claimed(user, claimed_items)

      {
        user: user,
        claimed_items: claimed_items,
        drops: status
      }
    end

    def self.pick_weighted_item(items)
      weights = items.map { |item| RARITY_WEIGHTS.fetch(item.rarity.to_s.downcase, 10) }
      total_weight = weights.sum
      target = rand(total_weight)

      cumulative = 0
      items.each_with_index do |item, idx|
        cumulative += weights[idx]
        return item if target < cumulative
      end

      items.last
    end
    private_class_method :pick_weighted_item
  end
end
