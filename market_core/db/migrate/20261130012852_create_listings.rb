class CreateListings < ActiveRecord::Migration[8.1]
  def change
    create_table :listings do |t|
      t.references :seller, null: false, foreign_key: { to_table: :users }
      t.references :item, null: false, foreign_key: true
      t.bigint :price_per_unit, null: false
      t.integer :quantity, null: false
      t.bigint :fee_paid, null: false, default: 0
      t.integer :status, null: false, default: 0
      t.datetime :expires_at, null: false

      t.timestamps
    end

    # Partial index for ultra-fast lowest-price queries on active market listings
    add_index :listings, %i[item_id price_per_unit], where: "status = 0", name: "index_listings_active_item_price"
    add_index :listings, %i[status price_per_unit]
    add_index :listings, :expires_at, where: "status = 0", name: "index_listings_active_expires_at"

    add_check_constraint :listings, "price_per_unit > 0", name: "listings_price_positive"
    add_check_constraint :listings, "quantity >= 0", name: "listings_quantity_non_negative"
    add_check_constraint :listings, "fee_paid >= 0", name: "listings_fee_non_negative"
  end
end
