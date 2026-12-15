class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  # A fresh install has no users: send everyone to the setup wizard instead of the sign-in page.
  prepend_before_action :redirect_fresh_install_to_setup
  before_action :finish_setup_first

  helper_method :current_user, :setting

  private
    def current_user = Current.user
    def setting = @setting ||= Setting.current

    def redirect_fresh_install_to_setup
      redirect_to setup_path unless User.exists?
    end

    def finish_setup_first
      redirect_to setup_path if current_user&.admin? && !setting.setup_complete?
    end

    def require_admin
      redirect_to root_path, alert: "Only admins can open that page." unless current_user&.admin?
    end
end
