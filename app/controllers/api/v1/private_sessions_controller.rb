# Lets a developer keep a session out of the stand-up, and let it back in.
class Api::V1::PrivateSessionsController < Api::V1::BaseController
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
