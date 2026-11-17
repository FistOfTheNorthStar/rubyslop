class Member < ApplicationRecord
  belongs_to :team
  has_many :expenses, dependent: :destroy

  has_secure_token :api_token
  enum :role, { member: "member", admin: "admin" }, default: :member

  normalizes :email, with: ->(e) { e.strip.downcase }
  validates :email, presence: true, uniqueness: true,
                    format: { with: URI::MailTo::EMAIL_REGEXP }
end
