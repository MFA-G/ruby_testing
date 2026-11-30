class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :username, null: false
      t.bigint :roubles, null: false, default: 500_000
      t.bigint :dollars, null: false, default: 0
      t.bigint :euros, null: false, default: 0
      t.decimal :trader_reputation, precision: 6, scale: 2, null: false, default: 0.20
      t.boolean :is_bot, null: false, default: false
      t.string :bot_personality

      t.timestamps
    end

    add_index :users, :username, unique: true
    add_check_constraint :users, "roubles >= 0", name: "users_roubles_non_negative"
    add_check_constraint :users, "dollars >= 0", name: "users_dollars_non_negative"
    add_check_constraint :users, "euros >= 0", name: "users_euros_non_negative"
  end
end
