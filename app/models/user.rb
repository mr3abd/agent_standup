class User < ApplicationRecord
  ROLES = %w[member lead admin].freeze

  has_secure_password
  has_many :sessions, dependent: :destroy
  has_many :agents, dependent: :destroy
  has_many :compacts, dependent: :destroy
  has_many :private_sessions, dependent: :delete_all
  belongs_to :squad, optional: true

  generates_token_for :invitation, expires_in: 14.days do
    invitation_accepted_at
  end

  normalizes :email_address, with: ->(e) { e.strip.downcase }
  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :name, presence: true
  validates :email_address, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: ROLES }
  validates :password, length: { minimum: 8 }, allow_nil: true

  scope :ordered, -> { order(Arel.sql("lower(name)")) }

  def admin? = role == "admin"
  def lead? = role == "lead"
  def invited? = invitation_accepted_at.nil?

  # People are added by an admin and choose their own password from the invite link.
  def self.invite!(attributes)
    create!(attributes.merge(password: SecureRandom.base58(32)))
  end
end
