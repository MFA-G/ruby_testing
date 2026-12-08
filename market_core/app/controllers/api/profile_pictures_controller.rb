module Api
  class ProfilePicturesController < BaseController
    before_action :ensure_human_user!, only: %i[create update destroy]

    # GET /api/account/profile_picture
    # Serves the authenticated user's profile picture via Redis read-through cache,
    # falling back to S3 or local disk storage.
    def show
      unless current_user.profile_picture?
        render json: { error: "not_found", message: "No profile picture set." }, status: :not_found
        return
      end

      cached = cache.fetch(user_id: current_user.id, avatar_key: current_user.avatar_key)
      if cached
        response.set_header("X-Cache", "HIT")
        send_image(cached[:data], cached[:content_type])
        return
      end

      stored = storage.fetch(current_user)
      if stored.nil?
        render json: { error: "not_found", message: "Profile picture file not found." }, status: :not_found
        return
      end

      cache.write(
        user_id: current_user.id,
        avatar_key: current_user.avatar_key,
        data: stored[:data],
        content_type: stored[:content_type]
      )
      response.set_header("X-Cache", "MISS")
      send_image(stored[:data], stored[:content_type])
    end

    # POST /api/account/profile_picture
    def create
      upsert_profile_picture(action: "created", status_code: :created)
    end

    # PATCH/PUT /api/account/profile_picture
    def update
      upsert_profile_picture(action: "updated", status_code: :ok)
    end

    # DELETE /api/account/profile_picture
    def destroy
      old_key = current_user.avatar_key
      old_storage = current_user.avatar_storage

      if old_key.present?
        storage.delete(key: old_key, storage: old_storage)
        cache.invalidate(user_id: current_user.id, avatar_key: old_key)
      end

      current_user.update!(
        avatar_key: nil,
        avatar_content_type: nil,
        avatar_storage: nil,
        avatar_updated_at: nil
      )

      Market::EventPublisher.publish_profile_picture_updated(current_user, action: "deleted")

      render json: { deleted: true, user: serialize_user(current_user) }, status: :ok
    end

    private

    def upsert_profile_picture(action:, status_code:)
      old_key = current_user.avatar_key
      result = storage.upload(current_user, params[:file])

      current_user.update!(
        avatar_key: result[:key],
        avatar_content_type: result[:content_type],
        avatar_storage: result[:storage],
        avatar_updated_at: Time.current
      )

      cache.invalidate(user_id: current_user.id, avatar_key: old_key) if old_key.present?
      cache.write(
        user_id: current_user.id,
        avatar_key: result[:key],
        data: result[:data],
        content_type: result[:content_type]
      )

      Market::EventPublisher.publish_profile_picture_updated(current_user, action: action)

      render json: { user: serialize_user(current_user) }, status: status_code
    end

    def send_image(data, content_type)
      response.set_header("Cache-Control", "private, max-age=300")
      response.set_header("X-Avatar-Storage", current_user.avatar_storage.to_s)
      send_data(data, type: content_type, disposition: "inline")
    end

    def ensure_human_user!
      return unless current_user.is_bot?

      render json: {
        error: "bot_account_forbidden",
        message: "Bot accounts cannot be modified or deleted."
      }, status: :forbidden
    end

    def storage
      @storage ||= ProfilePictures::Storage.new
    end

    def cache
      @cache ||= ProfilePictures::Cache.new
    end
  end
end
