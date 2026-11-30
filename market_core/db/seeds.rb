# Idempotent Tarkov Flea Market seed data.
# Safe to re-run anytime with `bin/rails db:seed`.

puts "Seeding Tarkov Flea Market items..."

items_data = [
  { name: "LEDX Skin Transilluminator", category: "Medical",     base_price: 920_000,   rarity: "legendary", icon_identifier: "ledx" },
  { name: "Salewa First Aid Kit",       category: "Medical",     base_price: 28_000,    rarity: "common",    icon_identifier: "salewa" },
  { name: "Grizzly Medical Kit",        category: "Medical",     base_price: 42_000,    rarity: "uncommon",  icon_identifier: "grizzly" },
  { name: "Graphics Card",              category: "Electronics", base_price: 680_000,   rarity: "epic",      icon_identifier: "gpu" },
  { name: "Military Power Filter",      category: "Electronics", base_price: 185_000,   rarity: "rare",      icon_identifier: "power_filter" },
  { name: "Tetriz Portable Console",    category: "Electronics", base_price: 145_000,   rarity: "rare",      icon_identifier: "tetriz" },
  { name: "CPU Fan",                    category: "Electronics", base_price: 16_000,    rarity: "common",    icon_identifier: "cpu_fan" },
  { name: "Physical Bitcoin",           category: "Barter",      base_price: 750_000,   rarity: "legendary", icon_identifier: "bitcoin" },
  { name: "Metal Fuel Tank",            category: "Barter",      base_price: 165_000,   rarity: "rare",      icon_identifier: "fuel_tank" },
  { name: "Screw Nuts",                 category: "Barter",      base_price: 19_000,    rarity: "common",    icon_identifier: "screw_nuts" },
  { name: "Fierce Hatchling Moonshine", category: "Provisions",  base_price: 290_000,   rarity: "epic",      icon_identifier: "moonshine" },
  { name: "Pack of Sugar",              category: "Provisions",  base_price: 68_000,    rarity: "uncommon",  icon_identifier: "sugar" },
  { name: "Alyonka Chocolate Bar",      category: "Provisions",  base_price: 34_000,    rarity: "common",    icon_identifier: "alyonka" },
  { name: "5.56x45mm M855A1 (30-pack)", category: "Ammo",        base_price: 54_000,    rarity: "rare",      icon_identifier: "m855a1" },
  { name: "7.62x39mm BP gzh (30-pack)", category: "Ammo",        base_price: 72_000,    rarity: "epic",      icon_identifier: "bp_762" },
  { name: "Dorm Room 314 Marked Key",   category: "Keys",        base_price: 1_850_000, rarity: "legendary", icon_identifier: "marked_key" }
]

items_by_icon = items_data.each_with_object({}) do |attrs, map|
  item = Item.find_or_initialize_by(name: attrs[:name])
  item.assign_attributes(attrs)
  item.save!
  map[item.icon_identifier] = item
end

puts "Seeding player and autonomous trader bots..."

player = User.find_or_create_by!(username: "player_1") do |u|
  u.roubles = 2_500_000
  u.dollars = 1_500
  u.euros = 800
  u.trader_reputation = 1.50
  u.is_bot = false
end

player_starting_stash = {
  "ledx" => 1,
  "gpu" => 2,
  "moonshine" => 3,
  "sugar" => 6,
  "salewa" => 5,
  "m855a1" => 4,
  "screw_nuts" => 10
}

player_starting_stash.each do |icon, qty|
  StashItem.find_or_create_by!(user: player, item: items_by_icon.fetch(icon), found_in_raid: true) do |si|
    si.quantity = qty
  end
end

bot_specs = [
  # 12 Undercutters — monitor lowest active prices and undercut by 1-5%
  { username: "PraporBot_01",     personality: "undercutter", roubles: 10_000_000 },
  { username: "TherapistBot_02",  personality: "undercutter", roubles: 10_000_000 },
  { username: "RagmanBot_03",     personality: "undercutter", roubles: 12_000_000 },
  { username: "FenceBot_04",      personality: "undercutter", roubles: 8_000_000 },
  { username: "SkierBot_11",      personality: "undercutter", roubles: 9_000_000 },
  { username: "Peacekeeper_12",   personality: "undercutter", roubles: 11_000_000 },
  { username: "Mechanic_13",      personality: "undercutter", roubles: 10_500_000 },
  { username: "JaegerBot_14",     personality: "undercutter", roubles: 8_500_000 },
  { username: "Lightkeeper_15",   personality: "undercutter", roubles: 13_000_000 },
  { username: "RefTrader_16",     personality: "undercutter", roubles: 9_500_000 },
  { username: "ReserveRat_17",    personality: "undercutter", roubles: 8_000_000 },
  { username: "LabsFlipper_18",   personality: "undercutter", roubles: 14_000_000 },

  # 8 Snipers — subscribe to Redis listing_created and race for deals < 80% base_price
  { username: "KillaSniper_05",   personality: "sniper",      roubles: 18_000_000 },
  { username: "TagillaSniper_06", personality: "sniper",      roubles: 15_000_000 },
  { username: "Shturman_07",      personality: "sniper",      roubles: 16_000_000 },
  { username: "Glukhar_19",       personality: "sniper",      roubles: 17_000_000 },
  { username: "Sanitar_20",       personality: "sniper",      roubles: 14_000_000 },
  { username: "Reshala_21",       personality: "sniper",      roubles: 15_000_000 },
  { username: "Knight_22",        personality: "sniper",      roubles: 19_000_000 },
  { username: "Birdeye_23",       personality: "sniper",      roubles: 16_500_000 },

  # 10 Hoarders / Casual Buyers — periodically buy active listings to keep liquidity moving
  { username: "ScavHoarder_08",   personality: "hoarder",     roubles: 11_000_000 },
  { username: "RatKing_09",       personality: "hoarder",     roubles: 9_500_000 },
  { username: "ChadTrader_10",    personality: "hoarder",     roubles: 13_000_000 },
  { username: "DormRunner_24",    personality: "hoarder",     roubles: 10_000_000 },
  { username: "Interchange_25",   personality: "hoarder",     roubles: 12_000_000 },
  { username: "CustomsScav_26",   personality: "hoarder",     roubles: 8_500_000 },
  { username: "Shoreline_27",     personality: "hoarder",     roubles: 11_500_000 },
  { username: "StreetsPMC_28",    personality: "hoarder",     roubles: 14_000_000 },
  { username: "FactoryTimmy_29",  personality: "hoarder",     roubles: 7_500_000 },
  { username: "WoodsLooter_30",   personality: "hoarder",     roubles: 10_500_000 }
]

bots = bot_specs.map do |spec|
  bot = User.find_or_create_by!(username: spec[:username]) do |u|
    u.roubles = spec[:roubles]
    u.dollars = 2_000
    u.euros = 1_000
    u.trader_reputation = 5.00
    u.is_bot = true
    u.bot_personality = spec[:personality]
  end

  # Give every bot a healthy stock of all items so the Go engine can trade immediately
  items_by_icon.each_value do |item|
    StashItem.find_or_create_by!(user: bot, item: item, found_in_raid: true) do |si|
      si.quantity = 20
    end
  end

  bot
end

if Listing.active.none?
  puts "Creating initial active market listings..."
  items_by_icon.values.each_with_index do |item, idx|
    seller_a = bots[idx % bots.length]
    seller_b = bots[(idx + 3) % bots.length]

    Listing.create!(
      seller: seller_a,
      item: item,
      price_per_unit: (item.base_price * 0.98).round,
      quantity: 3,
      fee_paid: (item.base_price * 0.05).round,
      status: :active,
      expires_at: 24.hours.from_now
    )

    Listing.create!(
      seller: seller_b,
      item: item,
      price_per_unit: (item.base_price * 1.05).round,
      quantity: 2,
      fee_paid: (item.base_price * 0.05).round,
      status: :active,
      expires_at: 24.hours.from_now
    )
  end
end

puts "Seed complete: #{User.count} users, #{Item.count} items, #{StashItem.count} stash stacks, #{Listing.active.count} active listings."
