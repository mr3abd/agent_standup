# Lets a developer keep a session out of the stand-up, and let it back in.
class Api::V1::PrivateSessionsController < Api::V1::BaseController
  # A repository token is shared, so it may only take back what was synced in that repository.
  before_action only: :create do
    if current_agent.repository_id && current_user.compacts.where(session_id: params[:session_id].to_s).where.not(repository_id: current_agent.repository_id).exists?
      render json: { error: "wrong_repository", message: "That session was synced from another repository" }, status: :forbidden
    end
  end

  def create
    result = Compacts::Withdraw.new(user: current_user, session_id: params[:session_id]).call
    render json: { session_id: params[:session_id], entries_removed: result.entries, alerts_removed: result.alerts }
  rescue Compacts::Ingest::Rejected => error
    render json: { error: error.code, message: error.message }, status: :unprocessable_entity
  end

  def destroy
    current_user.private_sessions.where(session_id: params[:session_id].to_s).destroy_all
    head :no_content
  end
end
