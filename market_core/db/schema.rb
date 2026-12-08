# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_08_000001) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "items", force: :cascade do |t|
    t.string "name", null: false
    t.string "category", null: false
    t.bigint "base_price", null: false
    t.string "rarity", default: "common", null: false
    t.string "icon_identifier", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category"], name: "index_items_on_category"
    t.index ["name"], name: "index_items_on_name", unique: true
    t.check_constraint "base_price > 0", name: "items_base_price_positive"
  end

  create_table "listings", force: :cascade do |t|
    t.bigint "seller_id", null: false
    t.bigint "item_id", null: false
    t.bigint "price_per_unit", null: false
    t.integer "quantity", null: false
    t.bigint "fee_paid", default: 0, null: false
    t.integer "status", default: 0, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_listings_active_expires_at", where: "(status = 0)"
    t.index ["item_id", "price_per_unit"], name: "index_listings_active_item_price", where: "(status = 0)"
    t.index ["item_id"], name: "index_listings_on_item_id"
    t.index ["seller_id"], name: "index_listings_on_seller_id"
    t.index ["status", "price_per_unit"], name: "index_listings_on_status_and_price_per_unit"
    t.check_constraint "fee_paid >= 0", name: "listings_fee_non_negative"
    t.check_constraint "price_per_unit > 0", name: "listings_price_positive"
    t.check_constraint "quantity >= 0", name: "listings_quantity_non_negative"
  end

  create_table "stash_items", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "item_id", null: false
    t.integer "quantity", default: 0, null: false
    t.boolean "found_in_raid", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["item_id"], name: "index_stash_items_on_item_id"
    t.index ["user_id", "item_id", "found_in_raid"], name: "index_stash_items_on_user_item_fir", unique: true
    t.index ["user_id"], name: "index_stash_items_on_user_id"
    t.check_constraint "quantity >= 0", name: "stash_items_quantity_non_negative"
  end

  create_table "transactions", force: :cascade do |t|
    t.bigint "listing_id", null: false
    t.bigint "buyer_id", null: false
    t.bigint "seller_id", null: false
    t.integer "quantity", default: 1, null: false
    t.bigint "total_price", null: false
    t.bigint "fee_paid", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["buyer_id"], name: "index_transactions_on_buyer_id"
    t.index ["created_at"], name: "index_transactions_on_created_at"
    t.index ["listing_id"], name: "index_transactions_on_listing_id"
    t.index ["seller_id"], name: "index_transactions_on_seller_id"
    t.check_constraint "fee_paid >= 0", name: "transactions_fee_non_negative"
    t.check_constraint "quantity > 0", name: "transactions_quantity_positive"
    t.check_constraint "total_price > 0", name: "transactions_total_price_positive"
  end

  create_table "users", force: :cascade do |t|
    t.string "username", null: false
    t.bigint "roubles", default: 500000, null: false
    t.bigint "dollars", default: 0, null: false
    t.bigint "euros", default: 0, null: false
    t.decimal "trader_reputation", precision: 6, scale: 2, default: "0.2", null: false
    t.boolean "is_bot", default: false, null: false
    t.string "bot_personality"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "drops_available", default: 2, null: false
    t.datetime "last_drop_granted_at"
    t.string "avatar_key"
    t.string "avatar_content_type"
    t.string "avatar_storage"
    t.datetime "avatar_updated_at"
    t.index ["username"], name: "index_users_on_username", unique: true
    t.check_constraint "avatar_storage IS NULL OR (avatar_storage::text = ANY (ARRAY['s3'::character varying, 'local'::character varying]::text[]))", name: "users_avatar_storage_valid"
    t.check_constraint "dollars >= 0", name: "users_dollars_non_negative"
    t.check_constraint "drops_available >= 0 AND drops_available <= 14", name: "users_drops_available_range"
    t.check_constraint "euros >= 0", name: "users_euros_non_negative"
    t.check_constraint "roubles >= 0", name: "users_roubles_non_negative"
  end

  add_foreign_key "listings", "items"
  add_foreign_key "listings", "users", column: "seller_id"
  add_foreign_key "stash_items", "items"
  add_foreign_key "stash_items", "users"
  add_foreign_key "transactions", "listings"
  add_foreign_key "transactions", "users", column: "buyer_id"
  add_foreign_key "transactions", "users", column: "seller_id"
end
