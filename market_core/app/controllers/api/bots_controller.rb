module Api
  class BotsController < BaseController
    # GET /api/bots — used by the Go Bot Engine to discover autonomous trader accounts
    def index
      bots = User.bots.order(:id)

      render json: {
        count: bots.size,
        bots: bots.map do |bot|
          {
            id: bot.id,
            username: bot.username,
            bot_personality: bot.bot_personality,
            roubles: bot.roubles,
            trader_reputation: bot.trader_reputation.to_f
          }
        end
      }
    end

    # POST /api/bots/restock — keeps autonomous bot supply & liquidity topped up
    # during long simulations (only affects is_bot: true accounts).
    def restock
      min_roubles = (params[:min_roubles].presence || 3_000_000).to_i
      min_qty = (params[:min_quantity].presence || 5).to_i
      restocked_users = 0
      restocked_stacks = 0

      items = Item.all.to_a
      User.bots.find_each do |bot|
        if bot.roubles < min_roubles
          bot.update!(roubles: min_roubles + 5_000_000)
          restocked_users += 1
        end

        items.each do |item|
          stack = StashItem.find_or_initialize_by(user: bot, item: item, found_in_raid: true)
          if (stack.quantity || 0) < min_qty
            stack.quantity = min_qty + 10
            stack.save!
            restocked_stacks += 1
          end
        end
      end

      render json: {
        restocked_users: restocked_users,
        restocked_stacks: restocked_stacks
      }
    end
  end
end
