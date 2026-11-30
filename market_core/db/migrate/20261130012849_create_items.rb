class CreateItems < ActiveRecord::Migration[8.1]
  def change
    create_table :items do |t|
      t.string :name, null: false
      t.string :category, null: false
      t.bigint :base_price, null: false
      t.string :rarity, null: false, default: "common"
      t.string :icon_identifier, null: false

      t.timestamps
    end

    add_index :items, :name, unique: true
    add_index :items, :category
    add_check_constraint :items, "base_price > 0", name: "items_base_price_positive"
  end
end
