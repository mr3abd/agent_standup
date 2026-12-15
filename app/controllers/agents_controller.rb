# "My agents": each person connects and revokes their own coding agents.
class AgentsController < ApplicationController
  before_action :set_agent, only: %i[show destroy regenerate status]

  def index
    @agents = current_user.agents.ordered
  end

  def new
    @agent = current_user.agents.new(name: "#{current_user.name} · Claude Code")
  end

  def create
    @agent = current_user.agents.new(params.require(:agent).permit(:name, :kind))
    if @agent.save
      @token = @agent.plain_token
      render :show
    else
      render :new, status: :unprocessable_entity
    end
  end

  def show
  end

  def status
    render partial: "agents/status", locals: { agent: @agent }
  end

  def regenerate
    @token = @agent.regenerate_token!
    flash.now[:notice] = "New token created. The old one no longer works."
    render :show
  end

  def destroy
    @agent.revoke!
    redirect_to agents_path, notice: "#{@agent.name} was revoked.", status: :see_other
  end

  private
    def set_agent = @agent = current_user.agents.find(params[:id])
end
