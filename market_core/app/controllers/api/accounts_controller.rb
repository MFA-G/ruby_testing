module Api
  class AccountsController < BaseController
    before_action :ensure_human_user!

    # PATCH /api/account
    # Renames the authenticated human trader's username.
    def update
      new_username = params[:username].to_s.strip
      if new_username.blank?
        render json: { error: "validation_error", message: "Username cannot be blank." },
               status: :unprocessable_content
        return
      end

      if new_username != current_user.username
        current_user.update!(username: new_username)
      end

      render json: { user: serialize_user(current_user) }, status: :ok
    rescue ActiveRecord::RecordNotUnique
      render json: { error: "validation_error", message: "Username has already been taken." },
             status: :unprocessable_content
    end

    # DELETE /api/account
    # Permanently deletes the authenticated human trader's account and associated records.
    def destroy
      deleted_username = current_user.username
      avatar_key = current_user.avatar_key
      avatar_storage = current_user.avatar_storage
      user_id = current_user.id

      ActiveRecord::Base.transaction do
        listing_ids = current_user.listings.select(:id)

        Transaction.where(buyer_id: current_user.id)
                   .or(Transaction.where(seller_id: current_user.id))
                   .or(Transaction.where(listing_id: listing_ids))
                   .delete_all

        Listing.where(seller_id: current_user.id).delete_all
        StashItem.where(user_id: current_user.id).delete_all
        current_user.destroy!
      end

      if avatar_key.present?
        ProfilePictures::Storage.new.delete(key: avatar_key, storage: avatar_storage)
        ProfilePictures::Cache.new.invalidate(user_id: user_id, avatar_key: avatar_key)
      end

      render json: { deleted: true, username: deleted_username }, status: :ok
    end

    private

    def ensure_human_user!
      return unless current_user.is_bot?

      render json: {
        error: "bot_account_forbidden",
        message: "Bot accounts cannot be modified or deleted."
      }, status: :forbidden
    end
  end
end
