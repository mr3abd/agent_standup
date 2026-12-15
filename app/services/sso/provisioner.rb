# Decides who a verified single sign-on identity is in this app:
# a person already linked to it, a person an admin added with the same email,
# or a new member when their email domain is allowed.
module Sso
  class Provisioner
    def initialize(claims, setting: Setting.current)
      @claims = claims.to_h.with_indifferent_access
      @setting = setting
    end

    def call
      raise Error, "The identity provider did not say who you are." if subject.blank?

      linked = User.find_by(sso_subject: subject)
      return accept(linked) if linked

      raise Error, "Your identity provider did not share an email address." if email.blank?
      unless email_verified?
        raise Error, "Your email address is not verified with the identity provider, so it cannot be used to sign in."
      end

      user = User.find_by(email_address: email)
      if user
        # Someone else is already linked to this email: a different identity must not take the account over.
        raise Error, "#{email} is already linked to another single sign-on identity. Ask an admin for help." if user.sso_subject.present?
        return accept(user, link: true)
      end

      unless @setting.sso_domain_allowed?(email)
        raise Error, "#{email} does not have access. Ask an admin to add you."
      end
      User.create!(name: name, email_address: email, role: "member", password: SecureRandom.base58(32),
                   sso_subject: subject, invitation_accepted_at: Time.current)
    rescue ActiveRecord::RecordInvalid => error
      raise Error, "Could not create your account: #{error.record.errors.full_messages.to_sentence}"
    end

    private
      # The subject is only unique inside one identity provider.
      def subject
        @claims[:sub].present? ? "#{@claims[:iss]}|#{@claims[:sub]}" : nil
      end

      def email = @claims[:email].to_s.strip.downcase.presence

      # Some providers (Microsoft Entra ID) never send email_verified; an admin can choose to trust them.
      def email_verified?
        verified = @claims[:email_verified]
        return @setting.sso_trust_unverified_email? if verified.nil?
        verified == true || verified == "true"
      end

      def name
        @claims[:name].to_s.squish.presence || [ @claims[:given_name], @claims[:family_name] ].compact_blank.join(" ").presence || email.split("@").first
      end

      def accept(user, link: false)
        changes = {}
        changes[:sso_subject] = subject if link
        changes[:invitation_accepted_at] = Time.current if user.invited?
        user.update!(changes) if changes.any?
        user
      end
  end
end
