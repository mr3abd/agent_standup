require "test_helper"

class SsoFlowTest < ActionDispatch::IntegrationTest
  # Stands in for the identity provider: no network.
  class FakeProvider
    cattr_accessor :claims, :seen

    def initialize(_setting, redirect_uri:) = @redirect_uri = redirect_uri

    def authorization_request
      Sso::Provider::Request.new(url: "https://idp.example.com/authorize?state=st-1&redirect_uri=#{CGI.escape(@redirect_uri)}", state: "st-1", nonce: "n-1", verifier: "v-1")
    end

    def claims_for(code:, nonce:, verifier:)
      self.class.seen = { code: code, nonce: nonce, verifier: verifier }
      raise Sso::Error, "Single sign-on failed. Try again, or ask an admin to check the SSO settings." if code == "bad"
      self.class.claims
    end
  end

  setup do
    complete_setup!(sso_enabled: true, sso_label: "Google", sso_issuer: "https://accounts.google.com", sso_client_id: "id", sso_client_secret: "secret", sso_domains: "acme.com")
    FakeProvider.claims = { iss: "https://accounts.google.com", sub: "g-1", email: "omar@acme.com", email_verified: true, name: "Omar" }
    @original = Sso::Provider.method(:new)
    Sso::Provider.define_singleton_method(:new) { |*args, **options| FakeProvider.new(*args, **options) }
  end

  teardown { Sso::Provider.define_singleton_method(:new, @original) }

  test "the sign-in page offers single sign-on and names the allowed domain" do
    get new_session_path
    assert_select "form[action='#{sso_path}'] button", "Sign in with Google"
    assert_includes response.body, "@acme.com"
    assert_select "input[name=password]"
  end

  test "a colleague signs in for the first time and lands on connecting an agent" do
    post sso_path
    assert_match %r{\Ahttps://idp\.example\.com/authorize}, response.location
    assert_includes response.location, CGI.escape("http://www.example.com/sso/callback")

    get sso_callback_path(code: "c-1", state: "st-1")
    assert_redirected_to new_agent_path
    assert_equal({ code: "c-1", nonce: "n-1", verifier: "v-1" }, FakeProvider.seen)
    assert_equal "member", User.find_by!(email_address: "omar@acme.com").role

    get alerts_path
    assert_response :success, "they are signed in"
  end

  test "a callback with a wrong, missing or reused state is refused" do
    post sso_path
    get sso_callback_path(code: "c-1", state: "forged")
    assert_redirected_to new_session_path
    assert_nil User.find_by(email_address: "omar@acme.com")

    get sso_callback_path(code: "c-1", state: "st-1")
    assert_redirected_to new_session_path, "the state was consumed by the first attempt"

    get sso_callback_path(code: "c-1")
    assert_redirected_to new_session_path
    assert_nil User.find_by(email_address: "omar@acme.com")
  end

  test "someone outside the domain, a provider error and a cancelled sign-in all return to the sign-in page" do
    FakeProvider.claims = FakeProvider.claims.merge(email: "eve@gmail.com")
    post sso_path
    get sso_callback_path(code: "c-1", state: "st-1")
    follow_redirect!
    assert_includes response.body, "eve@gmail.com does not have access"

    post sso_path
    get sso_callback_path(code: "bad", state: "st-1")
    assert_redirected_to new_session_path

    post sso_path
    get sso_callback_path(error: "access_denied", state: "st-1")
    follow_redirect!
    assert_includes response.body, "cancelled"
    assert_equal 0, Session.count
  end

  test "requiring single sign-on turns passwords off for members but not for admins" do
    Setting.current.update!(sso_only: true)
    member, admin = create_person("Mona"), create_person("Boss", role: "admin")

    get new_session_path
    assert_select "input[name=password]", false
    get new_session_path(password: 1)
    assert_select "input[name=password]"

    post session_path, params: { email_address: member.email_address, password: "password123" }
    assert_redirected_to new_session_path
    assert_equal 0, Session.count

    post session_path, params: { email_address: admin.email_address, password: "password123" }
    assert_redirected_to root_path
  end

  test "single sign-on routes are closed while it is not set up" do
    Setting.current.update!(sso_enabled: false)
    post sso_path
    assert_redirected_to new_session_path
    get sso_callback_path(code: "c-1", state: "st-1")
    assert_redirected_to new_session_path
    get new_session_path
    assert_select "form[action='#{sso_path}']", false
  end

  test "an admin saves the SSO settings and the secret is kept when left empty" do
    Setting.current.update!(sso_enabled: false)
    post session_path, params: { email_address: create_person("Boss", role: "admin").email_address, password: "password123" }
    base = { company_name: "Acme", timezone: "UTC", standup_time: "00:30", same_squad_days: 10, cross_squad_days: 15 }

    patch admin_settings_path, params: { setting: base.merge(sso_enabled: "1", sso_issuer: "https://login.example.com", sso_client_id: "new-id", sso_client_secret: "", sso_domains: "Acme.com; other.org", sso_only: "1") }
    assert_redirected_to admin_settings_path
    setting = Setting.current
    assert_equal [ true, "https://login.example.com", "new-id", "secret", "acme.com, other.org", true ],
      [ setting.sso_enabled, setting.sso_issuer, setting.sso_client_id, setting.sso_client_secret, setting.sso_domains, setting.sso_only ]
    assert_not_equal "secret", Setting.connection.select_value("SELECT sso_client_secret FROM settings")

    get admin_settings_path
    assert_includes response.body, "http://www.example.com/sso/callback"
  end
end
