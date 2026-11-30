class CreateTransactions < ActiveRecord::Migration[8.1]
  def change
    create_table :transactions do |t|
      t.references :listing, null: false, foreign_key: true
      t.references :buyer, null: false, foreign_key: { to_table: :users }
      t.references :seller, null: false, foreign_key: { to_table: :users }
      t.integer :quantity, null: false, default: 1
      t.bigint :total_price, null: false
      t.bigint :fee_paid, null: false, default: 0

      t.timestamps
    end

    add_index :transactions, :created_at
    add_check_constraint :transactions, "quantity > 0", name: "transactions_quantity_positive"
    add_check_constraint :transactions, "total_price > 0", name: "transactions_total_price_positive"
    add_check_constraint :transactions, "fee_paid >= 0", name: "transactions_fee_non_negative"
  end
end
