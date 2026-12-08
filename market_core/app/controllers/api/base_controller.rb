module Api
  # Shared base controller for all /api/* endpoints.
  # Centralizes error handling (`rescue_from` = Express error middleware)
  # and lightweight user resolution via the `X-Username` header.
  class BaseController < ApplicationController
    # Keep JSON request bodies flat (just like Express's express.json()),
    # rather than Rails auto-wrapping columns into params[:model_name].
    wrap_parameters false

    class UnauthorizedError < StandardError; end

    rescue_from UnauthorizedError do |e|
      render json: { error: "unauthorized", message: e.message }, status: :unauthorized
    end

    rescue_from ActiveRecord::RecordNotFound do |e|
      render json: { error: "not_found", message: e.message }, status: :not_found
    end

    rescue_from ActionController::ParameterMissing do |e|
      render json: { error: "bad_request", message: e.message }, status: :bad_request
    end

    rescue_from Market::Errors::ListingUnavailableError do |e|
      render json: { error: "listing_unavailable", message: e.message }, status: :conflict
    end

    rescue_from Market::Errors::InsufficientFundsError do |e|
      render json: { error: "insufficient_funds", message: e.message }, status: :unprocessable_content
    end

    rescue_from Market::Errors::InsufficientStockError do |e|
      render json: { error: "insufficient_stock", message: e.message }, status: :unprocessable_content
    end

    rescue_from Market::Errors::SelfPurchaseError do |e|
      render json: { error: "self_purchase", message: e.message }, status: :unprocessable_content
    end

    rescue_from Market::Errors::ForbiddenError do |e|
      render json: { error: "forbidden", message: e.message }, status: :forbidden
    end

    rescue_from Market::Errors::ValidationError do |e|
      render json: { error: "validation_error", message: e.message }, status: :unprocessable_content
    end

    rescue_from ActiveRecord::RecordInvalid do |e|
      render json: {
        error: "validation_error",
        message: e.record.errors.full_messages.join(", ")
      }, status: :unprocessable_content
    end

    private

    def current_user
      @current_user ||= begin
        username = request.headers["X-Username"].presence
        raise UnauthorizedError, "X-Username header is required" if username.nil?

        User.find_by!(username: username)
      end
    end

    def serialize_user(user)
      {
        id: user.id,
        username: user.username,
        roubles: user.roubles,
        dollars: user.dollars,
        euros: user.euros,
        trader_reputation: user.trader_reputation.to_f,
        is_bot: user.is_bot,
        profile_picture_url: user.profile_picture? ? "/api/account/profile_picture?v=#{user.avatar_updated_at&.to_i}" : nil,
        profile_picture_storage: user.avatar_storage
      }
    end

    def serialize_item(item)
      {
        id: item.id,
        name: item.name,
        category: item.category,
        base_price: item.base_price,
        rarity: item.rarity,
        icon_identifier: item.icon_identifier
      }
    end

    def serialize_listing(listing)
      {
        id: listing.id,
        item_id: listing.item_id,
        item_name: listing.item.name,
        category: listing.item.category,
        rarity: listing.item.rarity,
        icon_identifier: listing.item.icon_identifier,
        base_price: listing.item.base_price,
        seller_id: listing.seller_id,
        seller_username: listing.seller.username,
        seller_is_bot: listing.seller.is_bot,
        price_per_unit: listing.price_per_unit,
        quantity: listing.quantity,
        fee_paid: listing.fee_paid,
        status: listing.status,
        expires_at: listing.expires_at.iso8601,
        created_at: listing.created_at.iso8601
      }
    end

    def serialize_transaction(tx)
      {
        id: tx.id,
        listing_id: tx.listing_id,
        item_id: tx.listing.item_id,
        item_name: tx.listing.item.name,
        buyer_id: tx.buyer_id,
        buyer_username: tx.buyer.username,
        seller_id: tx.seller_id,
        seller_username: tx.seller.username,
        quantity: tx.quantity,
        total_price: tx.total_price,
        fee_paid: tx.fee_paid,
        timestamp: tx.timestamp.iso8601
      }
    end
  end
end
