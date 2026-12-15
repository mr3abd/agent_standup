# JSON API used by the client on each dev's machine. Authenticated with an agent token.
class Api::V1::BaseController < ActionController::API
  before_action :authenticate_agent

  private
    attr_reader :current_agent

    def authenticate_agent
      token = request.authorization.to_s[/\ABearer (.+)\z/, 1]
      @current_agent = Agent.authenticate(token)
      render json: { error: "unauthorized", message: "Missing, unknown or revoked agent token" }, status: :unauthorized unless @current_agent
    end

    def current_user = current_agent.user
end
