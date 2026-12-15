# Only work in registered repositories is ever accepted, so personal projects stay private.
class Repository < ApplicationRecord
  TOKEN_PREFIX = "asr_"
  # Where entries come from: developers' coding agents, pull requests sent by CI, or both.
  SOURCES = { "agents" => "Coding agents", "pull_requests" => "Pull requests (CI)", "both" => "Both" }.freeze

  validates :source, inclusion: { in: SOURCES.keys }

  scope :for_agents, -> { where(source: %w[agents both]) }

  def agents? = source != "pull_requests"
  def pull_requests? = source != "agents"

  has_many :compacts, dependent: :nullify
  has_many :agents, dependent: :destroy

  attr_reader :plain_token

  def self.authenticate(token)
    token.present? ? find_by(token_digest: Agent.digest(token)) : nil
  end

  # The token is shown once; only its digest is kept. Issuing a new one replaces the old one.
  def issue_token!
    @plain_token = TOKEN_PREFIX + SecureRandom.base58(40)
    update!(token_digest: Agent.digest(@plain_token), token_created_at: Time.current)
    @plain_token
  end

  def revoke_token! = update!(token_digest: nil, token_created_at: nil)
  def token? = token_digest.present?

  before_validation { self.remote_url = self.class.normalize_remote(remote_url) }
  before_validation { self.name = remote_url.to_s.split("/").last(2).join("/") if name.blank? }

  validates :name, presence: true
  validates :remote_url, presence: true, uniqueness: true

  scope :ordered, -> { order(Arel.sql("lower(name)")) }

  # "git@github.com:Acme/App.git" and "https://github.com/acme/app" both become "github.com/acme/app".
  def self.normalize_remote(url)
    value = url.to_s.strip.downcase
    return "" if value.empty?
    value = value.sub(%r{\A[a-z+]+://}, "").sub(/\A[^@\/]+@/, "")
    value = value.sub(/\A([^\/:]+):(\d+\/)?/, '\1/')
    value.sub(%r{/+\z}, "").sub(/\.git\z/, "")
  end

  def self.find_by_remote(url)
    normalized = normalize_remote(url)
    normalized.present? ? find_by(remote_url: normalized) : nil
  end
end
