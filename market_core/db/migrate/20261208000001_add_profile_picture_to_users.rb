class AddProfilePictureToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :avatar_key, :string
    add_column :users, :avatar_content_type, :string
    add_column :users, :avatar_storage, :string
    add_column :users, :avatar_updated_at, :datetime

    add_check_constraint :users,
                         "avatar_storage IS NULL OR avatar_storage IN ('s3', 'local')",
                         name: "users_avatar_storage_valid"
  end
end
