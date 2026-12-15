# Single sign-on through the company's identity provider (OpenID Connect).
class SsoController < ApplicationController
  allow_unauthenticated_access
  skip_before_action :finish_setup_first
  before_action :require_sso
  rate_limit to: 20, within: 3.minutes, with: -> { redirect_to new_session_path, alert: "Try again later." }

  # A POST, so another site cannot start a sign-in on someone's behalf with a link.
  def create
    request_data = provider.authorization_request
    session[:sso] = { "state" => request_data.state, "nonce" => request_data.nonce, "verifier" => request_data.verifier }
    redirect_to request_data.url, allow_other_host: true
  rescue StandardError => error
    Rails.logger.warn("SSO start failed: #{error.class}: #{error.message}")
    redirect_to new_session_path, alert: "Single sign-on is not reachable right now. Ask an admin to check the SSO settings."
  end

  def callback
    pending = session.delete(:sso) || {}
    if params[:state].blank? || pending["state"].blank? || !ActiveSupport::SecurityUtils.secure_compare(params[:state].to_s, pending["state"])
      raise Sso::Error, "That sign-in attempt expired. Please try again."
    end
    raise Sso::Error, "Sign-in was cancelled at the identity provider." if params[:error].present? || params[:code].blank?

    claims = provider.claims_for(code: params[:code], nonce: pending["nonce"], verifier: pending["verifier"])
    user = Sso::Provisioner.new(claims, setting: setting).call
    start_new_session_for user
    redirect_to user.agents.none? ? new_agent_path : after_authentication_url
  rescue Sso::Error => error
    redirect_to new_session_path, alert: error.message
  end

  private
    def require_sso
      redirect_to new_session_path, alert: "Single sign-on is not set up." unless setting.sso_ready?
    end

    def provider = Sso::Provider.new(setting, redirect_uri: sso_callback_url)
end
