require "test_helper"

module Api
  class DropsControllerTest < ActionDispatch::IntegrationTest
    include ActiveSupport::Testing::TimeHelpers

    setup do
      @suffix = SecureRandom.hex(4)
      @human = User.create!(
        username: "drop_human_#{@suffix}",
        roubles: 500_000,
        is_bot: false
      )
      @bot = User.create!(
        username: "drop_bot_#{@suffix}",
        roubles: 1_000_000,
        is_bot: true,
        bot_personality: "hoarder"
      )
      @item = Item.create!(
        name: "Test Drop Item #{@suffix}",
        category: "Medical",
        base_price: 25_000,
        rarity: "common",
        icon_identifier: "test_drop_#{@suffix}"
      )
    end

    test "GET /api/drops initializes 2 drops and accrues 2 per day up to 7 days (14 max)" do
      t0 = Time.zone.parse("2026-12-01 10:00:00")

      travel_to t0 do
        get "/api/drops", headers: { "X-Username" => @human.username }
        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal 2, body.dig("drops", "drops_available")
        assert_equal 14, body.dig("drops", "max_drops")
        assert_equal 2, body.dig("drops", "drops_per_day")
        assert_equal 7, body.dig("drops", "max_stack_days")
        assert_equal 12 * 3600, body.dig("drops", "seconds_until_next_drop")
      end

      # +12 hours -> +1 drop (total 3)
      travel_to t0 + 12.hours do
        get "/api/drops", headers: { "X-Username" => @human.username }
        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal 3, body.dig("drops", "drops_available")
      end

      # +3 days from t0 -> 2 initial + 6 accrued = 8
      travel_to t0 + 3.days do
        get "/api/drops", headers: { "X-Username" => @human.username }
        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal 8, body.dig("drops", "drops_available")
      end

      # +10 days from t0 -> capped at 14 (7 days * 2/day)
      travel_to t0 + 10.days do
        get "/api/drops", headers: { "X-Username" => @human.username }
        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal 14, body.dig("drops", "drops_available")
        assert_equal 0, body.dig("drops", "seconds_until_next_drop")
        assert_nil body.dig("drops", "next_drop_at")
      end
    end

    test "POST /api/drops/claim claims 1 drop and adds FIR item to stash" do
      t0 = Time.zone.parse("2026-12-01 10:00:00")

      travel_to t0 do
        post "/api/drops/claim", headers: { "X-Username" => @human.username }, as: :json
        assert_response :ok
        body = JSON.parse(response.body)

        assert_equal 1, body.dig("drops", "drops_available")
        claimed = body["claimed_items"]
        assert_equal 1, claimed.sum { |ci| ci["quantity"] }
        assert_operator @human.stash_items.found_in_raid_only.sum(:quantity), :>=, 1
      end
    end

    test "POST /api/drops/claim with claim_all claims all stacked drops and rejects when empty" do
      t0 = Time.zone.parse("2026-12-01 10:00:00")

      travel_to t0 do
        get "/api/drops", headers: { "X-Username" => @human.username }
      end

      # Advance 2 days -> 2 + 4 = 6 drops
      travel_to t0 + 2.days do
        post "/api/drops/claim",
             params: { claim_all: true },
             headers: { "X-Username" => @human.username },
             as: :json
        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal 0, body.dig("drops", "drops_available")
        assert_equal 6, body["claimed_items"].sum { |ci| ci["quantity"] }

        # Claiming again with 0 available returns 422
        post "/api/drops/claim", headers: { "X-Username" => @human.username }, as: :json
        assert_response :unprocessable_content
      end
    end

    test "bots can also claim free drops" do
      t0 = Time.zone.parse("2026-12-01 10:00:00")

      travel_to t0 do
        post "/api/drops/claim",
             params: { claim_all: true },
             headers: { "X-Username" => @bot.username },
             as: :json
        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal 0, body.dig("drops", "drops_available")
        assert_equal 2, body["claimed_items"].sum { |ci| ci["quantity"] }
        assert_equal 2, @bot.stash_items.found_in_raid_only.sum(:quantity)
      end
    end

    test "backward system clock shift does not grant negative or stuck drops" do
      t0 = Time.zone.parse("2026-12-04 12:00:00")

      travel_to t0 do
        get "/api/drops", headers: { "X-Username" => @human.username }
        assert_response :ok
      end

      travel_to t0 - 2.days do
        get "/api/drops", headers: { "X-Username" => @human.username }
        assert_response :ok
        body = JSON.parse(response.body)
        assert_equal 2, body.dig("drops", "drops_available")
        assert_equal 12 * 3600, body.dig("drops", "seconds_until_next_drop")
      end
    end
  end
end
