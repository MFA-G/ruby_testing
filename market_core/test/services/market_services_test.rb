require "test_helper"

class MarketServicesTest < ActiveSupport::TestCase
  setup do
    @item = Item.create!(
      name: "Test LEDX #{SecureRandom.hex(4)}",
      category: "Medical",
      base_price: 100_000,
      rarity: "legendary",
      icon_identifier: "ledx"
    )

    @seller = User.create!(
      username: "seller_#{SecureRandom.hex(4)}",
      roubles: 500_000,
      trader_reputation: 0.0
    )

    @buyer = User.create!(
      username: "buyer_#{SecureRandom.hex(4)}",
      roubles: 500_000,
      trader_reputation: 0.2
    )

    StashItem.create!(user: @seller, item: @item, quantity: 5, found_in_raid: true)
  end

  test "FeeCalculator charges ~5% at base_price and penalizes extreme pricing" do
    parity_fee = Market::FeeCalculator.calculate(
      base_price: 100_000,
      price_per_unit: 100_000,
      quantity: 1,
      trader_reputation: 0.0
    )
    assert_equal 5_000, parity_fee

    overpriced_fee = Market::FeeCalculator.calculate(
      base_price: 100_000,
      price_per_unit: 1_000_000,
      quantity: 1,
      trader_reputation: 0.0
    )
    assert_operator overpriced_fee, :>, 100_000

    high_rep_fee = Market::FeeCalculator.calculate(
      base_price: 100_000,
      price_per_unit: 100_000,
      quantity: 1,
      trader_reputation: 20.0
    )
    assert_equal 4_250, high_rep_fee

    assert_raises(Market::Errors::ValidationError) do
      Market::FeeCalculator.calculate(base_price: 100_000, price_per_unit: 0, quantity: 1)
    end
  end

  test "CreateListingService deducts stock and fee, creates listing, and publishes to Redis" do
    received = nil
    ready = Queue.new

    subscriber = Thread.new do
      sub_redis = Redis.new(url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0"))
      sub_redis.subscribe(Market::EventPublisher::CHANNEL_LISTING_CREATED) do |on|
        on.subscribe { ready << true }
        on.message do |_channel, message|
          parsed = JSON.parse(message)
          if parsed["seller_username"] == @seller.username
            received = parsed
            sub_redis.unsubscribe
          end
        end
      end
    ensure
      sub_redis&.close
    end

    ready.pop

    listing = Market::CreateListingService.call(
      seller: @seller,
      item_id: @item.id,
      price_per_unit: 100_000,
      quantity: 2
    )

    subscriber.join(3)

    assert listing.active?
    assert_equal 2, listing.quantity
    assert_equal 10_000, listing.fee_paid
    assert_equal 490_000, @seller.reload.roubles
    assert_equal 3, StashItem.find_by!(user: @seller, item: @item, found_in_raid: true).quantity

    assert_not_nil received, "Expected Redis listing_created event to be published"
    assert_equal "NEW_LISTING", received["event"]
    assert_equal listing.id, received["listing_id"]
    assert_equal 100_000, received["price_per_unit"]
  end

  test "CreateListingService raises InsufficientStockError without mutating balances" do
    assert_raises(Market::Errors::InsufficientStockError) do
      Market::CreateListingService.call(
        seller: @seller,
        item_id: @item.id,
        price_per_unit: 100_000,
        quantity: 99
      )
    end

    assert_equal 500_000, @seller.reload.roubles
    assert_equal 0, Listing.where(seller: @seller).count
  end

  test "PurchaseListingService handles partial and final buys with exact fee accounting" do
    listing = Market::CreateListingService.call(
      seller: @seller,
      item_id: @item.id,
      price_per_unit: 90_000,
      quantity: 3
    )

    seller_roubles_after_listing = @seller.reload.roubles

    # Partial purchase of 1 unit
    tx1 = Market::PurchaseListingService.call(listing_id: listing.id, buyer: @buyer, quantity: 1)
    assert_equal 90_000, tx1.total_price
    assert listing.reload.active?
    assert_equal 2, listing.quantity

    # Remaining purchase of 2 units
    tx2 = Market::PurchaseListingService.call(listing_id: listing.id, buyer: @buyer, quantity: 2)
    assert_equal 180_000, tx2.total_price
    assert listing.reload.sold?
    assert_equal 0, listing.quantity

    # Fee split across transactions matches original listing fee exactly
    assert_equal listing.fee_paid, tx1.fee_paid + tx2.fee_paid

    # Balances and non-FIR buyer stash updated accurately
    assert_equal 500_000 - 270_000, @buyer.reload.roubles
    assert_equal seller_roubles_after_listing + 270_000, @seller.reload.roubles
    buyer_stash = StashItem.find_by!(user: @buyer, item: @item, found_in_raid: false)
    assert_equal 3, buyer_stash.quantity
  end

  test "PurchaseListingService rejects self-purchase and insufficient funds" do
    listing = Market::CreateListingService.call(
      seller: @seller,
      item_id: @item.id,
      price_per_unit: 100_000,
      quantity: 1
    )

    assert_raises(Market::Errors::SelfPurchaseError) do
      Market::PurchaseListingService.call(listing_id: listing.id, buyer: @seller)
    end

    broke_buyer = User.create!(username: "broke_#{SecureRandom.hex(4)}", roubles: 500)
    assert_raises(Market::Errors::InsufficientFundsError) do
      Market::PurchaseListingService.call(listing_id: listing.id, buyer: broke_buyer)
    end

    assert listing.reload.active?
  end
end
