class Squad < ApplicationRecord
  has_many :users, dependent: :nullify
  has_many :compacts, dependent: :nullify

  normalizes :name, with: ->(name) { name.to_s.squish }
  validates :name, presence: true, uniqueness: { case_sensitive: false }

  scope :ordered, -> { order(Arel.sql("lower(name)")) }
end
