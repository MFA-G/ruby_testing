require "test_helper"

module Api
  class SessionsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @suffix = SecureRandom.hex(4)
      @human = User.create!(
        username: "human_#{@suffix}",
        roubles: 1_250_000,
        dollars: 200,
        euros: 100,
        trader_reputation: 2.50,
        is_bot: false
      )
      @bot = User.create!(
        username: "bot_#{@suffix}",
        roubles: 10_000_000,
        is_bot: true,
        bot_personality: "sniper"
      )
    end

    test "POST /api/session creates a new human user with starter defaults when username does not exist" do
      new_username = "fresh_pmc_#{@suffix}"

      assert_difference -> { User.count }, 1 do
        post "/api/session", params: { username: "  #{new_username}  " }, as: :json
      end

      assert_response :created
      body = JSON.parse(response.body)
      assert_equal true, body["created"]
      assert_equal new_username, body.dig("user", "username")
      assert_equal 500_000, body.dig("user", "roubles")
      assert_equal 0, body.dig("user", "dollars")
      assert_equal 0, body.dig("user", "euros")
      assert_equal 0.2, body.dig("user", "trader_reputation")
      assert_equal false, body.dig("user", "is_bot")
    end

    test "POST /api/session logs into existing human user without creating a duplicate" do
      assert_no_difference -> { User.count } do
        post "/api/session", params: { username: @human.username }, as: :json
      end

      assert_response :ok
      body = JSON.parse(response.body)
      assert_equal false, body["created"]
      assert_equal @human.username, body.dig("user", "username")
      assert_equal 1_250_000, body.dig("user", "roubles")
    end

    test "POST /api/session rejects bot accounts with 403 forbidden" do
      assert_no_difference -> { User.count } do
        post "/api/session", params: { username: @bot.username }, as: :json
      end

      assert_response :forbidden
      body = JSON.parse(response.body)
      assert_equal "bot_account_forbidden", body["error"]
    end

    test "POST /api/session rejects blank username with 422" do
      post "/api/session", params: { username: "   " }, as: :json
      assert_response :unprocessable_content
      assert_equal "validation_error", JSON.parse(response.body)["error"]
    end

    test "GET /api/stash without X-Username returns 401 unauthorized" do
      get "/api/stash", as: :json
      assert_response :unauthorized
      assert_equal "unauthorized", JSON.parse(response.body)["error"]
    end
  end
end
