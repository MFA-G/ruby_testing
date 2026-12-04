require "test_helper"

module Api
  class MarketApiTest < ActionDispatch::IntegrationTest
    setup do
      @suffix = SecureRandom.hex(4)

      @med_item = Item.create!(
        name: "API Salewa #{@suffix}",
        category: "Medical",
        base_price: 30_000,
        rarity: "common",
        icon_identifier: "salewa"
      )
      @gpu_item = Item.create!(
        name: "API GPU #{@suffix}",
        category: "Electronics",
        base_price: 600_000,
        rarity: "epic",
        icon_identifier: "gpu"
      )

      @player = User.create!(
        username: "player_1",
        roubles: 2_000_000,
        dollars: 500,
        euros: 250,
        trader_reputation: 1.50
      )
      @bot = User.create!(
        username: "bot_trader_#{@suffix}",
        roubles: 5_000_000,
        trader_reputation: 5.00,
        is_bot: true,
        bot_personality: "undercutter"
      )

      StashItem.create!(user: @player, item: @med_item, quantity: 4, found_in_raid: true)
      StashItem.create!(user: @bot, item: @gpu_item, quantity: 2, found_in_raid: true)
    end

    test "GET /api/stash returns player currencies, stash items, and active listings" do
      get "/api/stash", headers: { "X-Username" => @player.username }, as: :json
      assert_response :ok

      body = JSON.parse(response.body)
      assert_equal "player_1", body.dig("user", "username")
      assert_equal 2_000_000, body.dig("user", "roubles")
      assert_equal 1, body["stash_items"].size
      assert_equal @med_item.name, body["stash_items"].first["item_name"]
    end

    test "GET /api/listings filters by category, name query, and sorts lowest price first" do
      l_expensive = Market::CreateListingService.call(
        seller: @bot, item_id: @gpu_item.id, price_per_unit: 650_000, quantity: 1
      )
      l_cheap = Market::CreateListingService.call(
        seller: @bot, item_id: @gpu_item.id, price_per_unit: 590_000, quantity: 1
      )
      Market::CreateListingService.call(
        seller: @player, item_id: @med_item.id, price_per_unit: 29_000, quantity: 1
      )

      get "/api/listings", params: { category: "Electronics", q: "GPU" }
      assert_response :ok

      body = JSON.parse(response.body)
      assert_equal 2, body["count"]
      assert_equal [ l_cheap.id, l_expensive.id ], body["listings"].map { |l| l["id"] }
    end

    test "GET /api/listings/fee_preview computes dynamic listing fee" do
      get "/api/listings/fee_preview",
          params: {
            item_id: @med_item.id,
            price_per_unit: 30_000,
            quantity: 2
          },
          headers: { "X-Username" => @player.username }
      assert_response :ok

      body = JSON.parse(response.body)
      assert_operator body["fee"], :>, 0
      assert_equal true, body["can_afford"]
    end

    test "POST /api/listings creates listing and POST /api/listings/:id/buy executes atomic purchase" do
      # Bot creates a GPU listing using X-Username header
      post "/api/listings",
           params: { item_id: @gpu_item.id, price_per_unit: 550_000, quantity: 1 },
           headers: { "X-Username" => @bot.username },
           as: :json
      assert_response :created

      created = JSON.parse(response.body)
      listing_id = created.dig("listing", "id")
      assert_equal "active", created.dig("listing", "status")

      # Bot cannot buy its own listing (422)
      post "/api/listings/#{listing_id}/buy",
           headers: { "X-Username" => @bot.username },
           as: :json
      assert_response :unprocessable_content
      assert_equal "self_purchase", JSON.parse(response.body)["error"]

      # Player buys the listing
      post "/api/listings/#{listing_id}/buy",
           headers: { "X-Username" => @player.username },
           as: :json
      assert_response :ok

      purchase = JSON.parse(response.body)
      assert_equal 550_000, purchase.dig("transaction", "total_price")
      assert_equal "sold", purchase.dig("listing", "status")
      assert_equal 2_000_000 - 550_000, purchase["buyer_roubles"]

      # Second buy attempt returns 409 Conflict
      post "/api/listings/#{listing_id}/buy",
           headers: { "X-Username" => @player.username },
           as: :json
      assert_response :conflict
      assert_equal "listing_unavailable", JSON.parse(response.body)["error"]

      # Transaction shows up in GET /api/transactions
      get "/api/transactions", as: :json
      assert_response :ok
      txs = JSON.parse(response.body)["transactions"]
      assert_equal listing_id, txs.first["listing_id"]
    end

    test "GET /api/items and GET /api/bots return catalog and bot roster" do
      get "/api/items", as: :json
      assert_response :ok
      items_body = JSON.parse(response.body)
      assert_includes items_body["categories"], "Electronics"
      assert_includes items_body["categories"], "Medical"

      get "/api/bots", as: :json
      assert_response :ok
      bots_body = JSON.parse(response.body)
      assert_equal 1, bots_body["count"]
      assert_equal @bot.username, bots_body["bots"].first["username"]
    end

    test "PATCH /api/listings/:id edits listing and adjusts fee, and DELETE /api/listings/:id cancels with flat fee penalty" do
      post "/api/listings",
           params: { item_id: @med_item.id, price_per_unit: 30_000, quantity: 2 },
           headers: { "X-Username" => @player.username },
           as: :json
      assert_response :created
      created = JSON.parse(response.body)
      listing_id = created.dig("listing", "id")

      # Bot cannot edit player's listing (403)
      patch "/api/listings/#{listing_id}",
            params: { price_per_unit: 25_000 },
            headers: { "X-Username" => @bot.username },
            as: :json
      assert_response :forbidden
      assert_equal "forbidden", JSON.parse(response.body)["error"]

      # Player edits price and quantity
      patch "/api/listings/#{listing_id}",
            params: { price_per_unit: 45_000, quantity: 3 },
            headers: { "X-Username" => @player.username },
            as: :json
      assert_response :ok
      edited = JSON.parse(response.body)
      assert_equal 45_000, edited.dig("listing", "price_per_unit")
      assert_equal 3, edited.dig("listing", "quantity")
      assert_operator edited["fee_delta"], :>, 0

      # Bot cannot cancel player's listing (403)
      delete "/api/listings/#{listing_id}",
             headers: { "X-Username" => @bot.username },
             as: :json
      assert_response :forbidden

      # Player cancels listing -> flat percentage off fee refunded, items returned
      delete "/api/listings/#{listing_id}",
             headers: { "X-Username" => @player.username },
             as: :json
      assert_response :ok
      cancelled = JSON.parse(response.body)
      assert_equal "cancelled", cancelled.dig("listing", "status")
      assert_equal 3, cancelled["cancelled_quantity"]
      assert_operator cancelled["cancellation_fee"], :>=, 0
      assert_operator cancelled["fee_refund"], :>, 0

      # Cannot buy cancelled listing (409)
      post "/api/listings/#{listing_id}/buy",
           headers: { "X-Username" => @bot.username },
           as: :json
      assert_response :conflict
    end
  end
end
