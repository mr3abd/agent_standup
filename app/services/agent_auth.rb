# Turns the credentials of an API or MCP request into the Agent that is calling.
#
# A personal token ("asu_...") names one agent directly. A repository token ("asr_...") is shared
# by everyone who works in that repository, so the caller also says who they are with their git
# email; each person then gets their own agent for that repository, which an admin can revoke.
class AgentAuth
  Failure = Data.define(:code, :message, :status)

  UNAUTHORIZED = Failure.new("unauthorized", "Missing, unknown or revoked token", :unauthorized)

  def self.call(request)
    new(token: request.authorization.to_s[/\ABearer (.+)\z/, 1], email: request.headers["X-Agent-Standup-Email"]).call
  end

  def initialize(token:, email: nil)
    @token = token.to_s
    @email = email.to_s.strip.downcase
  end

  # Returns an Agent, or a Failure that says what to tell the caller.
  def call
    return Agent.personal.authenticate(@token) || UNAUTHORIZED unless @token.start_with?(Repository::TOKEN_PREFIX)

    repository = Repository.authenticate(@token) or return UNAUTHORIZED
    return Failure.new("email_required", "Send the developer's git email in the X-Agent-Standup-Email header", :unprocessable_entity) if @email.blank?

    user = User.find_by(email_address: @email)
    return Failure.new("unknown_person", "Nobody here has the email #{@email}. An admin must add them under People.", :forbidden) unless user

    agent = user.agents.find_by(repository: repository) ||
            user.agents.create!(repository: repository, name: "#{user.name} · Claude Code · #{repository.name}")
    agent.revoked? ? UNAUTHORIZED : agent
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    UNAUTHORIZED
  end
end
