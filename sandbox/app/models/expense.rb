class Expense < ApplicationRecord
  belongs_to :member
  has_one :team, through: :member

  enum :status, { pending: "pending", approved: "approved", rejected: "rejected" }, default: :pending

  normalizes :currency, with: ->(c) { c.strip.upcase }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :currency, format: { with: /\A[A-Z]{3}\z/ }
  validates :description, presence: true, length: { maximum: 500 }
  validates :receipt_url, format: { with: %r{\Ahttps?://\S+\z}i }, allow_blank: true
end
