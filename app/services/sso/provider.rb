# Talks to the company's identity provider over OpenID Connect (authorization code flow with PKCE).
# Works with anything that publishes /.well-known/openid-configuration: Google Workspace,
# Microsoft Entra ID, Okta, Auth0, Keycloak and others.
module Sso
  class Provider
    Request = Struct.new(:url, :state, :nonce, :verifier, keyword_init: true)

    def initialize(setting, redirect_uri:)
      @setting = setting
      @redirect_uri = redirect_uri
    end

    # Where to send the browser, plus the values to remember in the session until it comes back.
    def authorization_request
      state, nonce, verifier = SecureRandom.urlsafe_base64(32), SecureRandom.urlsafe_base64(32), SecureRandom.urlsafe_base64(48)
      challenge = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(verifier), padding: false)
      url = client.authorization_uri(scope: %w[openid email profile], state: state, nonce: nonce, code_challenge: challenge, code_challenge_method: "S256")
      Request.new(url: url, state: state, nonce: nonce, verifier: verifier)
    end

    # Exchanges the code for an ID token, checks its signature, issuer, audience, expiry and nonce,
    # and returns its claims.
    def claims_for(code:, nonce:, verifier:)
      client.authorization_code = code
      token = client.access_token!(code_verifier: verifier)
      raise Error, "The identity provider did not return an ID token." if token.id_token.blank?

      id_token = OpenIDConnect::ResponseObject::IdToken.decode(token.id_token, config.jwks)
      id_token.verify!(issuer: config.issuer, client_id: @setting.sso_client_id, nonce: nonce)
      id_token.raw_attributes.to_h.with_indifferent_access
    rescue Error
      raise
    rescue StandardError => error
      Rails.logger.warn("SSO sign-in failed: #{error.class}: #{error.message}")
      raise Error, "Single sign-on failed. Try again, or ask an admin to check the SSO settings."
    end

    # Used by "Save and test" in Settings: can the provider's configuration be read?
    def check!
      config.issuer
    rescue StandardError => error
      raise Error, "Could not read #{@setting.sso_issuer}/.well-known/openid-configuration (#{error.message.to_s.truncate(200)})"
    end

    private
      def config
        @config ||= OpenIDConnect::Discovery::Provider::Config.discover!(@setting.sso_issuer.chomp("/"))
      end

      def client
        @client ||= OpenIDConnect::Client.new(
          identifier: @setting.sso_client_id, secret: @setting.sso_client_secret, redirect_uri: @redirect_uri,
          authorization_endpoint: config.authorization_endpoint, token_endpoint: config.token_endpoint
        )
      end
  end
end
