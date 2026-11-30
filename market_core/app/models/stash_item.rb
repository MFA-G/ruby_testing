class StashItem < ApplicationRecord
  belongs_to :user
  belongs_to :item

  validates :quantity, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :item_id, uniqueness: { scope: %i[user_id found_in_raid] }

  scope :in_stock, -> { where("quantity > 0") }
  scope :found_in_raid_only, -> { where(found_in_raid: true) }
end
