require "test_helper"

module Api
  class AccountsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @suffix = SecureRandom.hex(4)
      @human = User.create!(
        username: "human_#{@suffix}",
        roubles: 500_000,
        is_bot: false
      )
      @other = User.create!(
        username: "other_#{@suffix}",
        roubles: 500_000,
        is_bot: false
      )
      @bot = User.create!(
        username: "bot_#{@suffix}",
        roubles: 1_000_000,
        is_bot: true,
        bot_personality: "sniper"
      )
      @item = Item.create!(
        name: "Test Item #{@suffix}",
        category: "Barter",
        base_price: 10_000,
        rarity: "common",
        icon_identifier: "test_item_#{@suffix}"
      )
    end

    test "PATCH /api/account updates username for authenticated human user" do
      new_name = "renamed_#{@suffix}"

      patch "/api/account",
            params: { username: "  #{new_name}  " },
            headers: { "X-Username" => @human.username },
            as: :json

      assert_response :ok
      body = JSON.parse(response.body)
      assert_equal new_name, body.dig("user", "username")
      assert_equal new_name, @human.reload.username
    end

    test "PATCH /api/account rejects blank username with 422" do
      patch "/api/account",
            params: { username: "   " },
            headers: { "X-Username" => @human.username },
            as: :json

      assert_response :unprocessable_content
      assert_equal "validation_error", JSON.parse(response.body)["error"]
    end

    test "PATCH /api/account rejects duplicate username with 422" do
      patch "/api/account",
            params: { username: @other.username },
            headers: { "X-Username" => @human.username },
            as: :json

      assert_response :unprocessable_content
      assert_equal "validation_error", JSON.parse(response.body)["error"]
    end

    test "PATCH /api/account rejects bot accounts with 403" do
      patch "/api/account",
            params: { username: "bot_renamed_#{@suffix}" },
            headers: { "X-Username" => @bot.username },
            as: :json

      assert_response :forbidden
      assert_equal "bot_account_forbidden", JSON.parse(response.body)["error"]
    end

    test "PATCH /api/account without X-Username returns 401" do
      patch "/api/account", params: { username: "nobody" }, as: :json
      assert_response :unauthorized
    end

    test "DELETE /api/account deletes user along with stash items, listings, and transactions" do
      StashItem.create!(user: @human, item: @item, quantity: 2, found_in_raid: true)
      listing = Listing.create!(
        seller: @human,
        item: @item,
        price_per_unit: 10_000,
        quantity: 1,
        fee_paid: 100,
        status: :active,
        expires_at: 1.day.from_now
      )
      Transaction.create!(
        listing: listing,
        buyer: @other,
        seller: @human,
        quantity: 1,
        total_price: 10_000,
        fee_paid: 100
      )

      assert_difference -> { User.count }, -1 do
        delete "/api/account", headers: { "X-Username" => @human.username }, as: :json
      end

      assert_response :ok
      body = JSON.parse(response.body)
      assert_equal true, body["deleted"]
      assert_equal @human.username, body["username"]
      assert_nil User.find_by(id: @human.id)
      assert_equal 0, StashItem.where(user_id: @human.id).count
      assert_equal 0, Listing.where(seller_id: @human.id).count
    end

    test "DELETE /api/account rejects bot accounts with 403" do
      assert_no_difference -> { User.count } do
        delete "/api/account", headers: { "X-Username" => @bot.username }, as: :json
      end

      assert_response :forbidden
      assert_equal "bot_account_forbidden", JSON.parse(response.body)["error"]
    end

    test "DELETE /api/account without X-Username returns 401" do
      delete "/api/account", as: :json
      assert_response :unauthorized
    end
  end
end
