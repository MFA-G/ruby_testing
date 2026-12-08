class User < ApplicationRecord
  BOT_PERSONALITIES = %w[undercutter sniper hoarder].freeze
  AVATAR_STORAGE_BACKENDS = %w[s3 local].freeze

  has_many :stash_items, dependent: :destroy
  has_many :items, through: :stash_items
  has_many :listings, foreign_key: :seller_id, inverse_of: :seller, dependent: :restrict_with_error
  has_many :purchases, class_name: "Transaction", foreign_key: :buyer_id, inverse_of: :buyer, dependent: :restrict_with_error
  has_many :sales, class_name: "Transaction", foreign_key: :seller_id, inverse_of: :seller, dependent: :restrict_with_error

  validates :username, presence: true, uniqueness: true
  validates :roubles, :dollars, :euros, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :trader_reputation, numericality: true
  validates :bot_personality, inclusion: { in: BOT_PERSONALITIES }, allow_nil: true
  validates :avatar_storage, inclusion: { in: AVATAR_STORAGE_BACKENDS }, allow_nil: true
  validates :drops_available, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 14 }

  scope :bots, -> { where(is_bot: true) }
  scope :humans, -> { where(is_bot: false) }

  def profile_picture?
    avatar_key.present?
  end
end
