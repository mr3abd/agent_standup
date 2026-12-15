# A coding agent installation that belongs to one person, e.g. "Omar · Claude Code · MacBook".
# It authenticates to the API and the MCP endpoint with a bearer token; only the digest is stored.
class Agent < ApplicationRecord
  KINDS = { "claude_code" => "Claude Code" }.freeze
  TOKEN_PREFIX = "asu_"

  belongs_to :user
  # Set for agents that sign in with a repository token (repo mode). They may only sync that repository.
  belongs_to :repository, optional: true
  has_many :compacts, dependent: :nullify

  attr_reader :plain_token

  normalizes :name, with: ->(name) { name.to_s.squish }
  validates :name, presence: true
  validates :kind, inclusion: { in: KINDS.keys }

  before_validation :issue_token, on: :create

  scope :active, -> { where(revoked_at: nil) }
  scope :personal, -> { where(repository_id: nil) }
  scope :ordered, -> { order(created_at: :desc) }

  def self.digest(token) = OpenSSL::Digest::SHA256.hexdigest(token.to_s)

  def self.authenticate(token)
    return if token.blank?
    active.find_by(token_digest: digest(token))
  end

  def issue_token
    @plain_token = TOKEN_PREFIX + SecureRandom.base58(40)
    self.token_digest = self.class.digest(@plain_token)
  end

  def regenerate_token!
    issue_token
    update!(revoked_at: nil)
    plain_token
  end

  def revoke! = update!(revoked_at: Time.current)
  def revoked? = revoked_at.present?
  def synced? = last_synced_at.present?
  def kind_label = KINDS.fetch(kind, kind)
end
