module Api
  class TransactionsController < BaseController
    # GET /api/transactions?limit=50 — recent market trade feed
    def index
      limit = (params[:limit].presence || 50).to_i.clamp(1, 100)
      txs = Transaction.includes(:buyer, :seller, listing: :item)
                       .order(created_at: :desc)
                       .limit(limit)

      render json: {
        count: txs.size,
        transactions: txs.map { |tx| serialize_transaction(tx) }
      }
    end
  end
end
