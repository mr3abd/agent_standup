# A short-lived request from a coding agent to be connected to someone's account.
#
# The client asks for a code and keeps a secret. The person opens the code in the browser while
# signed in and approves it; the client then collects the new agent token with its secret. The
# token never appears on screen or in the agent's conversation.
class Pairing < ApplicationRecord
  LIFETIME = 10.minutes
  ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".chars.freeze # no 0/O or 1/I

  belongs_to :agent, optional: true
  encrypts :agent_token

  attr_reader :plain_secret

  scope :live, -> { where(expires_at: Time.current..) }

  def self.normalize(code)
    letters = code.to_s.upcase.gsub(/[^A-Z0-9]/, "")
    letters.length == 8 ? "#{letters[0, 4]}-#{letters[4, 4]}" : nil
  end

  def self.start!(machine: nil)
    where(expires_at: ...Time.current).delete_all
    pairing = new(machine: machine.to_s.squish.truncate(80).presence, expires_at: LIFETIME.from_now)
    pairing.instance_variable_set(:@plain_secret, SecureRandom.base58(40))
    pairing.secret_digest = Agent.digest(pairing.plain_secret)
    pairing.code = Array.new(8) { ALPHABET.sample(random: SecureRandom) }.join.insert(4, "-")
    pairing.save!
    pairing
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  def self.find_live(code) = live.find_by(code: normalize(code))

  def approved? = approved_at.present?

  def approve!(user:, name:)
    transaction do
      agent = user.agents.create!(name: name)
      update!(agent: agent, agent_token: agent.plain_token, approved_at: Time.current)
      agent
    end
  end

  # Hands the token over once, to whoever holds the secret, and forgets it.
  def claim!(secret)
    return unless approved? && ActiveSupport::SecurityUtils.secure_compare(secret_digest, Agent.digest(secret))
    agent_token.tap { destroy! }
  end
end
