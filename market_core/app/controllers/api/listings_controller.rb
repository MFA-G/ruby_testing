module Api
  class ListingsController < BaseController
    # GET /api/listings?category=Medical&q=LEDX&item_id=1&sort=price_asc&limit=100
    def index
      scope = Listing.live.includes(:item, :seller)
      scope = scope.by_category(params[:category])
      scope = scope.search_name(params[:q].presence || params[:search])
      scope = scope.where(item_id: params[:item_id]) if params[:item_id].present?

      scope = case params[:sort]
              when "price_desc" then scope.order(price_per_unit: :desc, created_at: :asc)
              when "newest"     then scope.order(created_at: :desc)
              else                   scope.lowest_price_first
              end

      limit = (params[:limit].presence || 100).to_i.clamp(1, 200)
      listings = scope.limit(limit)

      render json: {
        count: listings.size,
        listings: listings.map { |l| serialize_listing(l) }
      }
    end

    # GET /api/listings/fee_preview?item_id=1&price_per_unit=900000&quantity=1
    def fee_preview
      item = Item.find(params.require(:item_id))
      price_per_unit = params.require(:price_per_unit).to_i
      quantity = (params[:quantity].presence || 1).to_i

      fee = Market::FeeCalculator.calculate(
        base_price: item.base_price,
        price_per_unit: price_per_unit,
        quantity: quantity,
        trader_reputation: current_user.trader_reputation
      )

      render json: {
        item_id: item.id,
        item_name: item.name,
        base_price: item.base_price,
        price_per_unit: price_per_unit,
        quantity: quantity,
        fee: fee,
        trader_reputation: current_user.trader_reputation.to_f,
        can_afford: current_user.roubles >= fee
      }
    end

    # POST /api/listings
    def create
      payload = listing_params

      found_in_raid =
        if payload.key?(:found_in_raid) && !payload[:found_in_raid].nil?
          ActiveModel::Type::Boolean.new.cast(payload[:found_in_raid])
        end

      listing = Market::CreateListingService.call(
        seller: current_user,
        item_id: payload.require(:item_id),
        price_per_unit: payload.require(:price_per_unit),
        quantity: payload.require(:quantity),
        found_in_raid: found_in_raid
      )

      render json: {
        listing: serialize_listing(listing),
        seller_roubles: current_user.reload.roubles
      }, status: :created
    end

    # PATCH/PUT /api/listings/:id
    def update
      payload = edit_listing_params

      result = Market::EditListingService.call(
        listing_id: params[:id],
        seller: current_user,
        price_per_unit: payload[:price_per_unit],
        quantity: payload[:quantity]
      )

      render json: {
        listing: serialize_listing(result.listing.reload),
        previous_price: result.previous_price,
        previous_quantity: result.previous_quantity,
        fee_delta: result.fee_delta,
        seller_roubles: current_user.reload.roubles
      }, status: :ok
    end

    # DELETE /api/listings/:id
    def destroy
      result = Market::CancelListingService.call(
        listing_id: params[:id],
        seller: current_user
      )

      render json: {
        listing: serialize_listing(result.listing.reload),
        cancelled_quantity: result.cancelled_quantity,
        cancellation_fee: result.cancellation_fee,
        fee_refund: result.fee_refund,
        seller_roubles: current_user.reload.roubles
      }, status: :ok
    end

    # POST /api/listings/:id/buy
    def buy
      tx = Market::PurchaseListingService.call(
        listing_id: params[:id],
        buyer: current_user,
        quantity: params[:quantity].presence
      )

      render json: {
        transaction: serialize_transaction(tx),
        listing: serialize_listing(tx.listing.reload),
        buyer_roubles: current_user.reload.roubles
      }, status: :ok
    end

    private

    def listing_params
      source = params[:listing].present? ? params.require(:listing) : params
      source.permit(:item_id, :price_per_unit, :quantity, :found_in_raid)
    end

    def edit_listing_params
      source = params[:listing].present? ? params.require(:listing) : params
      source.permit(:price_per_unit, :quantity)
    end
  end
end
