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

  # Emails and usernames this person commits with, besides their sign-in email.
  normalizes :git_identities, with: ->(value) { value.to_s.downcase.split(/[\s,;]+/).compact_blank.uniq.join(", ").presence }

  def git_identity_list = git_identities.to_s.split(", ")

  # Finds the author of a pull request by commit email or by username on the git host.
  def self.find_by_git(email: nil, login: nil)
    keys = [ email, login ].map { |value| value.to_s.strip.downcase }.compact_blank
    return if keys.empty?
    find_by(email_address: keys) || where.not(git_identities: nil).find { |user| (user.git_identity_list & keys).any? }
  end
  def lead? = role == "lead"
  def invited? = invitation_accepted_at.nil?

  # People are added by an admin and choose their own password from the invite link.
  def self.invite!(attributes)
    create!(attributes.merge(password: SecureRandom.base58(32)))
  end
end
