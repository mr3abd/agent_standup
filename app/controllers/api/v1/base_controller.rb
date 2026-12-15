# JSON API used by the client on each dev's machine. Authenticated with an agent token.
class Api::V1::BaseController < ActionController::API
  before_action :authenticate_agent

  private
    attr_reader :current_agent

    def authenticate_agent
      case AgentAuth.call(request)
      in Agent => agent then @current_agent = agent
      in AgentAuth::Failure => failure then render json: { error: failure.code, message: failure.message }, status: failure.status
      end
    end

    def current_user = current_agent.user
end
