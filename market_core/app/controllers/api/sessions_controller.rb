module Api
  class SessionsController < BaseController
    # POST /api/session
    # Logs into an existing human account or creates a new one if the username
    # does not exist yet. Bot accounts (is_bot = true) are rejected.
    def create
      username = params[:username].to_s.strip
      if username.blank?
        render json: { error: "validation_error", message: "Username cannot be blank." },
               status: :unprocessable_content
        return
      end

      user = User.find_by(username: username)
      if user&.is_bot?
        render json: {
          error: "bot_account_forbidden",
          message: "Bot accounts cannot be used for player login."
        }, status: :forbidden
        return
      end

      created = false
      if user.nil?
        user = User.create!(username: username, is_bot: false)
        created = true
      end

      render json: {
        user: serialize_user(user),
        created: created
      }, status: (created ? :created : :ok)
    rescue ActiveRecord::RecordNotUnique
      user = User.find_by!(username: username)
      if user.is_bot?
        render json: {
          error: "bot_account_forbidden",
          message: "Bot accounts cannot be used for player login."
        }, status: :forbidden
      else
        render json: { user: serialize_user(user), created: false }, status: :ok
      end
    end
  end
end
