# One nightly run: compares compacts inside and across squads and raises alerts.
class Standup < ApplicationRecord
  STATUSES = %w[running completed failed].freeze

  has_many :alerts, dependent: :nullify

  validates :date, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }

  scope :recent_first, -> { order(date: :desc) }

  def completed? = status == "completed"
  def failed? = status == "failed"
  def running? = status == "running"

  def compacts = Compact.on(date)
  def stat(key) = stats[key.to_s].to_i
end
