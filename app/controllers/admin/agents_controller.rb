class Admin::AgentsController < Admin::BaseController
  def index
    @agents = Agent.includes(user: :squad).order(revoked_at: :desc, last_synced_at: :desc)
  end

  def destroy
    agent = Agent.find(params[:id])
    agent.revoke!
    redirect_to admin_agents_path, notice: "#{agent.name} was revoked.", status: :see_other
  end
end
