module Api
  class StashController < BaseController
    # GET /api/stash
    def show
      stash_items = current_user.stash_items
                                .in_stock
                                .includes(:item)
                                .joins(:item)
                                .order("items.name ASC, stash_items.found_in_raid DESC")

      active_listings = current_user.listings
                                    .live
                                    .includes(:item, :seller)
                                    .order(created_at: :desc)

      render json: {
        user: {
          id: current_user.id,
          username: current_user.username,
          roubles: current_user.roubles,
          dollars: current_user.dollars,
          euros: current_user.euros,
          trader_reputation: current_user.trader_reputation.to_f,
          is_bot: current_user.is_bot
        },
        stash_items: stash_items.map do |si|
          {
            id: si.id,
            item_id: si.item_id,
            item_name: si.item.name,
            category: si.item.category,
            base_price: si.item.base_price,
            rarity: si.item.rarity,
            icon_identifier: si.item.icon_identifier,
            quantity: si.quantity,
            found_in_raid: si.found_in_raid
          }
        end,
        active_listings: active_listings.map { |l| serialize_listing(l) }
      }
    end
  end
end
