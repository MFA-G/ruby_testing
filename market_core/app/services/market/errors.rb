module Market
  # Domain error hierarchy matching Zeitwerk's filename-to-constant convention:
  #   app/services/market/errors.rb -> Market::Errors
  module Errors
    class BaseError < StandardError; end
    class ValidationError < BaseError; end
    class InsufficientFundsError < BaseError; end
    class InsufficientStockError < BaseError; end
    class ListingUnavailableError < BaseError; end
    class SelfPurchaseError < BaseError; end
    class ForbiddenError < BaseError; end
  end
end
