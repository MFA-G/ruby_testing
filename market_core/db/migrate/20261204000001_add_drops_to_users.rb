class AddDropsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :drops_available, :integer, default: 2, null: false
    add_column :users, :last_drop_granted_at, :datetime

    add_check_constraint :users, "drops_available >= 0 AND drops_available <= 14", name: "users_drops_available_range"
  end
end
