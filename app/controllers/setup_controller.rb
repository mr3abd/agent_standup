# First-run wizard. Everything a new installation needs is set here, in the browser:
# no environment variables, no console.
class SetupController < ApplicationController
  layout "plain"
  STEPS = %w[account company llm team agent].freeze

  allow_unauthenticated_access
  skip_before_action :redirect_fresh_install_to_setup, :finish_setup_first
  before_action :require_setup_admin
  before_action :set_step

  def show
    @user = User.new if @step == "account"
  end

  def update
    case @step
    when "account" then update_account
    when "company" then update_company
    when "llm" then update_llm
    when "team" then update_team
    when "agent" then update_agent
    end
  end

  private
    def fresh? = !User.exists?

    def require_setup_admin
      return if fresh?
      return redirect_to(new_session_path) unless authenticated?
      return redirect_to(root_path, alert: "Only admins can open that page.") unless current_user.admin?
      redirect_to root_path if setting.setup_complete? && params[:step].blank? && request.get?
    end

    def set_step
      @step = fresh? ? "account" : (STEPS - [ "account" ]).include?(params[:step]) ? params[:step] : "company"
      @steps = STEPS
    end

    def update_account
      return redirect_to(setup_path) unless fresh?

      @user = User.new(params.require(:user).permit(:name, :email_address, :password))
      @user.role = "admin"
      @user.invitation_accepted_at = Time.current
      if @user.save
        start_new_session_for @user
        redirect_to setup_path(step: "company")
      else
        render :show, status: :unprocessable_entity
      end
    end

    def update_company
      if setting.update(params.require(:setting).permit(:company_name, :timezone, :standup_time, :same_squad_days, :cross_squad_days))
        redirect_to setup_path(step: "llm")
      else
        render :show, status: :unprocessable_entity
      end
    end

    def update_llm
      unless setting.update(SettingParams.llm(params))
        return render :show, status: :unprocessable_entity
      end

      if params[:test].present?
        @test_results = ConnectionTest.new(setting).results
        render :show
      else
        redirect_to setup_path(step: "team")
      end
    end

    def update_team
      squad_name = params[:squad_name].to_s.squish
      remote = params[:repository_remote].to_s.strip
      @errors = []

      if squad_name.present?
        squad = Squad.where("lower(name) = ?", squad_name.downcase).first_or_create(name: squad_name)
        squad.persisted? ? current_user.update(squad: squad) : @errors.concat(squad.errors.full_messages)
      end
      if remote.present?
        repository = Repository.find_by_remote(remote) || Repository.create(remote_url: remote)
        @errors.concat(repository.errors.full_messages) unless repository.persisted?
      end

      @errors.any? ? render(:show, status: :unprocessable_entity) : redirect_to(setup_path(step: "agent"))
    end

    def update_agent
      if params[:finish].present?
        setting.update!(setup_completed_at: Time.current) unless setting.setup_complete?
        return redirect_to root_path, notice: "Setup is complete. Alerts appear here after the first stand-up."
      end

      @agent = current_user.agents.create(name: params[:agent_name].presence || "#{current_user.name} · Claude Code")
      @token = @agent.plain_token if @agent.persisted?
      render :show, status: (@agent.persisted? ? :ok : :unprocessable_entity)
    end
end
