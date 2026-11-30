class Item < ApplicationRecord
  RARITIES = %w[common uncommon rare epic legendary].freeze

  has_many :stash_items, dependent: :destroy
  has_many :listings, dependent: :restrict_with_error

  validates :name, presence: true, uniqueness: true
  validates :category, presence: true
  validates :base_price, numericality: { only_integer: true, greater_than: 0 }
  validates :rarity, inclusion: { in: RARITIES }
  validates :icon_identifier, presence: true
end
