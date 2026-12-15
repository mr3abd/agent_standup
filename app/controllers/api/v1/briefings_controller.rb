# What an agent should know before it starts: printed into its context at session start.
class Api::V1::BriefingsController < Api::V1::BaseController
  def show
    briefing = Briefing.new(user: current_user, repository: Repository.find_by_remote(params[:repository_remote]), branch: params[:branch])
    render json: { text: briefing.to_text, alerts: briefing.alerts.map(&:as_brief) }
  end
end
