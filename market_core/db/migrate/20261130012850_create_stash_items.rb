class CreateStashItems < ActiveRecord::Migration[8.1]
  def change
    create_table :stash_items do |t|
      t.references :user, null: false, foreign_key: true
      t.references :item, null: false, foreign_key: true
      t.integer :quantity, null: false, default: 0
      t.boolean :found_in_raid, null: false, default: true

      t.timestamps
    end

    add_index :stash_items, %i[user_id item_id found_in_raid], unique: true, name: "index_stash_items_on_user_item_fir"
    add_check_constraint :stash_items, "quantity >= 0", name: "stash_items_quantity_non_negative"
  end
end
