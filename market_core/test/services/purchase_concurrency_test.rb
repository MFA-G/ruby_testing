require "test_helper"

# Verifies PostgreSQL `SELECT ... FOR UPDATE` row-level locking under real
# multi-threaded contention: 5 snipers racing for the same 1-unit listing.
class PurchaseConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @suffix = SecureRandom.hex(4)
    @item = Item.create!(
      name: "Race GPU #{@suffix}",
      category: "Electronics",
      base_price: 500_000,
      rarity: "epic",
      icon_identifier: "gpu"
    )
    @seller = User.create!(username: "race_seller_#{@suffix}", roubles: 100_000)
    StashItem.create!(user: @seller, item: @item, quantity: 1, found_in_raid: true)

    @listing = Market::CreateListingService.call(
      seller: @seller,
      item_id: @item.id,
      price_per_unit: 300_000,
      quantity: 1
    )

    @buyers = 5.times.map do |i|
      User.create!(username: "sniper_#{i}_#{@suffix}", roubles: 1_000_000)
    end
  end

  teardown do
    Transaction.where(listing_id: @listing&.id).delete_all
    Listing.where(id: @listing&.id).delete_all
    user_ids = [ @seller&.id, *@buyers&.map(&:id) ].compact
    StashItem.where(user_id: user_ids).delete_all
    User.where(id: user_ids).delete_all
    Item.where(id: @item&.id).delete_all
  end

  test "only one concurrent sniper wins a 1-unit listing" do
    start_gate = Queue.new
    results = Queue.new

    threads = @buyers.map do |buyer|
      Thread.new do
        # Block until all 5 threads are spawned so they race simultaneously
        start_gate.pop

        ActiveRecord::Base.connection_pool.with_connection do
          tx = Market::PurchaseListingService.call(listing_id: @listing.id, buyer: buyer)
          results << [ :ok, buyer.id, tx.id ]
        end
      rescue Market::Errors::ListingUnavailableError => e
        results << [ :unavailable, buyer.id, e.message ]
      end
    end

    # Release all 5 threads at once
    @buyers.size.times { start_gate << true }
    threads.each(&:join)

    outcomes = Array.new(@buyers.size) { results.pop }
    winners = outcomes.select { |status, _, _| status == :ok }
    losers  = outcomes.select { |status, _, _| status == :unavailable }

    assert_equal 1, winners.size, "Expected exactly 1 sniper to win, got: #{outcomes.inspect}"
    assert_equal 4, losers.size

    @listing.reload
    assert @listing.sold?
    assert_equal 0, @listing.quantity
    assert_equal 1, Transaction.where(listing_id: @listing.id).count

    # Seller received payment exactly once
    assert_equal 100_000 - @listing.fee_paid + 300_000, @seller.reload.roubles

    # Exactly 1 buyer paid 300_000 and received 1 item; the other 4 remain untouched
    winner_id = winners.first[1]
    @buyers.each do |b|
      b.reload
      if b.id == winner_id
        assert_equal 700_000, b.roubles
        assert_equal 1, StashItem.find_by!(user: b, item: @item, found_in_raid: false).quantity
      else
        assert_equal 1_000_000, b.roubles
        assert_nil StashItem.find_by(user: b, item: @item)
      end
    end
  end
end
