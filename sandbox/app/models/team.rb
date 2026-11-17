class Team < ApplicationRecord
  has_many :members, dependent: :destroy
  has_many :expenses, through: :members

  validates :name, presence: true
end
