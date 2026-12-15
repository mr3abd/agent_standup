# Tells the client who it is and which repositories it may sync,
# so it can skip unregistered (personal) projects without sending anything.
class Api::V1::MeController < Api::V1::BaseController
  def show
    setting = Setting.current
    render json: {
      agent: { id: current_agent.id, name: current_agent.name, kind: current_agent.kind },
      user: { name: current_user.name, squad: current_user.squad&.name },
      company: setting.company_name,
      timezone: setting.time_zone.tzinfo.name,
      repositories: current_agent.repository ? [ current_agent.repository.remote_url ] : Repository.for_agents.ordered.pluck(:remote_url)
    }
  end
end
