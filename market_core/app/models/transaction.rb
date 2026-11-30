class Transaction < ApplicationRecord
  belongs_to :listing
  belongs_to :buyer, class_name: "User", inverse_of: :purchases
  belongs_to :seller, class_name: "User", inverse_of: :sales

  validates :quantity, numericality: { only_integer: true, greater_than: 0 }
  validates :total_price, numericality: { only_integer: true, greater_than: 0 }
  validates :fee_paid, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  def timestamp
    created_at
  end
end
