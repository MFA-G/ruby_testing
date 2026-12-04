module Api
  class DropsController < BaseController
    # GET /api/drops — syncs drop stack against system time and returns current status
    def show
      status = Drops::SyncService.call(current_user)

      render json: {
        user: serialize_user(current_user),
        drops: status
      }
    end

    # POST /api/drops/claim — claims 1 drop (default), `count` drops, or `claim_all: true`
    def claim
      claim_all = ActiveModel::Type::Boolean.new.cast(params[:claim_all])
      count = params[:count].presence || 1

      result = Drops::ClaimService.call(
        user: current_user,
        count: count,
        claim_all: claim_all
      )

      render json: {
        user: serialize_user(result[:user]),
        claimed_items: result[:claimed_items],
        drops: result[:drops]
      }
    end
  end
end
