require "test_helper"

class SsoProvisionerTest < ActiveSupport::TestCase
  ISSUER = "https://accounts.google.com"

  setup do
    Setting.current.update!(sso_enabled: true, sso_issuer: ISSUER, sso_client_id: "id", sso_client_secret: "secret", sso_domains: "Acme.com, @acme.co.uk")
  end

  def claims(**overrides)
    { iss: ISSUER, sub: "g-1", email: "Omar@Acme.com", email_verified: true, name: "Omar Hassan" }.merge(overrides)
  end

  def sign_in(**overrides) = Sso::Provisioner.new(claims(**overrides), setting: Setting.current).call

  test "anyone in an allowed domain gets a member account on first sign-in" do
    user = sign_in

    assert_equal [ "Omar Hassan", "omar@acme.com", "member", "#{ISSUER}|g-1" ], [ user.name, user.email_address, user.role, user.sso_subject ]
    assert_not user.invited?
    assert_nil user.squad
    assert_equal user, sign_in, "the second sign-in finds the same account"
    assert_equal "pat@acme.co.uk", sign_in(sub: "g-2", email: "pat@acme.co.uk").email_address
  end

  test "other domains are refused, including look-alikes" do
    %w[omar@gmail.com omar@evil-acme.com omar@acme.com.evil.io omar@sub.acme.com].each do |email|
      error = assert_raises(Sso::Error, email) { sign_in(email: email) }
      assert_includes error.message, "does not have access"
    end
    assert_nil User.find_by(sso_subject: "#{ISSUER}|g-1")
  end

  test "with no domains listed, only people an admin added can sign in" do
    Setting.current.update!(sso_domains: "")
    assert_raises(Sso::Error) { sign_in }

    invited = User.invite!(name: "Omar", email_address: "omar@acme.com", role: "lead")
    user = sign_in
    assert_equal [ invited, "lead" ], [ user, user.role ]
    assert_not user.invited?
  end

  test "an added person outside the allowed domains can still sign in" do
    contractor = User.invite!(name: "Con", email_address: "con@agency.io")
    assert_equal contractor, sign_in(sub: "g-9", email: "con@agency.io")
  end

  test "an unverified email is refused unless the admin chose to trust the provider" do
    assert_raises(Sso::Error) { sign_in(email_verified: false) }
    error = assert_raises(Sso::Error) { sign_in(email_verified: nil) }
    assert_includes error.message, "not verified"

    Setting.current.update!(sso_trust_unverified_email: true)
    assert_equal "omar@acme.com", sign_in(email_verified: nil).email_address
    assert_raises(Sso::Error, "an explicit false is never trusted") { sign_in(sub: "g-3", email: "x@acme.com", email_verified: false) }
  end

  test "a different identity cannot take over an account by presenting its email" do
    admin = users(:one)
    admin.update!(email_address: "boss@acme.com")
    assert_equal admin, sign_in(sub: "boss-real", email: "boss@acme.com")

    error = assert_raises(Sso::Error) { sign_in(sub: "attacker", email: "boss@acme.com") }
    assert_includes error.message, "already linked"
    assert_equal "#{ISSUER}|boss-real", admin.reload.sso_subject
  end

  test "a linked person is recognised even after their email changes at the provider" do
    user = sign_in
    assert_equal user, sign_in(email: "omar.hassan@acme.com")
    assert_equal "omar@acme.com", user.reload.email_address
  end

  test "claims without a subject or an email are refused" do
    assert_raises(Sso::Error) { sign_in(sub: nil) }
    assert_raises(Sso::Error) { sign_in(email: " ") }
  end

  test "domains are normalised and validated" do
    setting = Setting.current
    assert_equal %w[acme.com acme.co.uk], setting.sso_domain_list
    assert_not setting.update(sso_domains: "acme"), "a bare word is not a domain"
    assert_not setting.update(sso_domains: "acme.com", sso_issuer: "http://idp.example.com"), "the issuer must be https"
    assert_not setting.update(sso_domains: "acme.com", sso_issuer: "https://accounts.google.com", sso_client_id: "")
  end
end
