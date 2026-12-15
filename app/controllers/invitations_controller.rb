# An invited person opens their link, chooses a password and is signed in.
class InvitationsController < ApplicationController
  layout "plain"
  allow_unauthenticated_access
  skip_before_action :finish_setup_first
  before_action :set_user

  def show
  end

  def update
    if @user.update(params.require(:user).permit(:name, :password).merge(invitation_accepted_at: Time.current))
      start_new_session_for @user
      redirect_to new_agent_path, notice: "Welcome. Connect your coding agent to join the stand-up."
    else
      render :show, status: :unprocessable_entity
    end
  end

  private
    def set_user
      @user = User.find_by_token_for(:invitation, params[:token])
      redirect_to new_session_path, alert: "That invitation link is no longer valid. Ask an admin for a new one." unless @user
    end
end
