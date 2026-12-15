class SessionsController < ApplicationController
  layout "plain"
  allow_unauthenticated_access only: %i[ new create ]
  skip_before_action :finish_setup_first
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_path, alert: "Try again later." }

  def new
  end

  def create
    if user = User.authenticate_by(params.permit(:email_address, :password))
      # With "SSO only", passwords keep working for admins, so a broken SSO setup cannot lock everyone out.
      if setting.sso_ready? && setting.sso_only? && !user.admin?
        return redirect_to new_session_path, alert: "Use \"#{setting.sso_button_label}\" to sign in."
      end
      start_new_session_for user
      redirect_to after_authentication_url
    else
      redirect_to new_session_path, alert: "Try another email address or password."
    end
  end

  def destroy
    terminate_session
    redirect_to new_session_path, status: :see_other
  end
end
