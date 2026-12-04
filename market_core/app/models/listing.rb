class Listing < ApplicationRecord
  belongs_to :seller, class_name: "User", inverse_of: :listings
  belongs_to :item
  has_many :transactions, dependent: :restrict_with_error

  enum :status, { active: 0, sold: 1, expired: 2, cancelled: 3 }

  validates :price_per_unit, numericality: { only_integer: true, greater_than: 0 }
  validates :quantity, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :fee_paid, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :expires_at, presence: true

  scope :live, -> { active.where("expires_at > ? AND quantity > 0", Time.current) }
  scope :lowest_price_first, -> { order(price_per_unit: :asc, created_at: :asc) }
  scope :by_category, ->(category) { joins(:item).where(items: { category: category }) if category.present? }
  scope :search_name, ->(query) {
    joins(:item).where("items.name ILIKE ?", "%#{sanitize_sql_like(query)}%") if query.present?
  }

  def purchasable?(requested_quantity = 1)
    active? && expires_at > Time.current && quantity >= requested_quantity
  end
end
