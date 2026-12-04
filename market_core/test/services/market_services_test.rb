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

  test "EditListingService adjusts price, quantity, stash, and market fee delta" do
    listing = Market::CreateListingService.call(
      seller: @seller,
      item_id: @item.id,
      price_per_unit: 100_000,
      quantity: 2
    )
    initial_fee = listing.fee_paid # 10,000
    assert_equal 10_000, initial_fee
    assert_equal 490_000, @seller.reload.roubles
    assert_equal 3, StashItem.find_by!(user: @seller, item: @item, found_in_raid: true).quantity

    # Increase price and quantity -> charges extra fee and deducts extra stock
    up_result = Market::EditListingService.call(
      listing_id: listing.id,
      seller: @seller,
      price_per_unit: 200_000,
      quantity: 3
    )
    expected_new_fee = Market::FeeCalculator.calculate(
      base_price: @item.base_price,
      price_per_unit: 200_000,
      quantity: 3,
      trader_reputation: @seller.trader_reputation
    )
    assert_equal expected_new_fee - initial_fee, up_result.fee_delta
    assert_operator up_result.fee_delta, :>, 0
    assert_equal 500_000 - expected_new_fee, @seller.reload.roubles
    assert_equal 2, StashItem.find_by!(user: @seller, item: @item, found_in_raid: true).quantity
    assert_equal 200_000, listing.reload.price_per_unit
    assert_equal 3, listing.quantity
    assert_equal expected_new_fee, listing.fee_paid

    # Decrease price and quantity -> refunds fee delta and returns stock to stash
    down_result = Market::EditListingService.call(
      listing_id: listing.id,
      seller: @seller,
      price_per_unit: 100_000,
      quantity: 1
    )
    assert_equal 5_000 - expected_new_fee, down_result.fee_delta
    assert_operator down_result.fee_delta, :<, 0
    assert_equal 500_000 - 5_000, @seller.reload.roubles
    assert_equal 4, StashItem.find_by!(user: @seller, item: @item, found_in_raid: true).quantity
    assert_equal 100_000, listing.reload.price_per_unit
    assert_equal 1, listing.quantity
    assert_equal 5_000, listing.fee_paid
  end

  test "EditListingService rejects non-owner, insufficient funds, and insufficient stock" do
    listing = Market::CreateListingService.call(
      seller: @seller,
      item_id: @item.id,
      price_per_unit: 100_000,
      quantity: 2
    )

    assert_raises(Market::Errors::ForbiddenError) do
      Market::EditListingService.call(listing_id: listing.id, seller: @buyer, price_per_unit: 90_000)
    end

    assert_raises(Market::Errors::InsufficientStockError) do
      Market::EditListingService.call(listing_id: listing.id, seller: @seller, quantity: 99)
    end

    @seller.update!(roubles: 0)
    assert_raises(Market::Errors::InsufficientFundsError) do
      Market::EditListingService.call(listing_id: listing.id, seller: @seller, price_per_unit: 500_000)
    end
  end

  test "CancelListingService returns stock and refunds fee minus flat percentage penalty" do
    listing = Market::CreateListingService.call(
      seller: @seller,
      item_id: @item.id,
      price_per_unit: 100_000,
      quantity: 2
    )
    assert_equal 10_000, listing.fee_paid
    assert_equal 490_000, @seller.reload.roubles
    assert_equal 3, StashItem.find_by!(user: @seller, item: @item, found_in_raid: true).quantity

    result = Market::CancelListingService.call(listing_id: listing.id, seller: @seller)

    expected_penalty = (10_000 * Market::CancelListingService::CANCELLATION_FEE_RATE).round
    expected_refund = 10_000 - expected_penalty

    assert listing.reload.cancelled?
    assert_equal 0, listing.quantity
    assert_equal 2, result.cancelled_quantity
    assert_equal expected_penalty, result.cancellation_fee
    assert_equal expected_refund, result.fee_refund
    assert_equal 490_000 + expected_refund, @seller.reload.roubles
    assert_equal 5, StashItem.find_by!(user: @seller, item: @item, found_in_raid: true).quantity

    assert_raises(Market::Errors::ListingUnavailableError) do
      Market::CancelListingService.call(listing_id: listing.id, seller: @seller)
    end
  end

  test "CancelListingService accounts for partial sales before cancelling" do
    listing = Market::CreateListingService.call(
      seller: @seller,
      item_id: @item.id,
      price_per_unit: 100_000,
      quantity: 2
    )
    # 1 of 2 sold -> 5,000 fee recorded on tx, 5,000 remaining fee
    tx = Market::PurchaseListingService.call(listing_id: listing.id, buyer: @buyer, quantity: 1)
    assert_equal 5_000, tx.fee_paid
    roubles_before_cancel = @seller.reload.roubles

    result = Market::CancelListingService.call(listing_id: listing.id, seller: @seller)
    expected_penalty = (5_000 * Market::CancelListingService::CANCELLATION_FEE_RATE).round
    expected_refund = 5_000 - expected_penalty

    assert_equal 1, result.cancelled_quantity
    assert_equal expected_penalty, result.cancellation_fee
    assert_equal expected_refund, result.fee_refund
    assert_equal roubles_before_cancel + expected_refund, @seller.reload.roubles
    assert_equal 4, StashItem.find_by!(user: @seller, item: @item, found_in_raid: true).quantity
  end
end
