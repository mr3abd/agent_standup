# Company-wide configuration. There is exactly one row; use Setting.current.
class Setting < ApplicationRecord
  LLM_PROVIDERS = {
    "anthropic" => { label: "Anthropic (Claude)", default_model: "claude-sonnet-5-5" },
    "openai" => { label: "OpenAI", default_model: "gpt-4o-mini" },
    "google_gemini" => { label: "Google Gemini", default_model: "gemini-2.0-flash" },
    "deepseek" => { label: "DeepSeek", default_model: "deepseek-chat" },
    "ollama" => { label: "Ollama (local)", default_model: "llama3.1" }
  }.freeze

  DEEPSEEK_URL = "https://api.deepseek.com/".freeze

  # Anthropic and DeepSeek have no embedding model, so the embedding provider is chosen separately.
  EMBEDDING_PROVIDERS = {
    "openai" => { label: "OpenAI", default_model: "text-embedding-3-small" },
    "google_gemini" => { label: "Google Gemini", default_model: "text-embedding-004" },
    "ollama" => { label: "Ollama (local)", default_model: "nomic-embed-text" }
  }.freeze

  encrypts :llm_api_key
  encrypts :embedding_api_key
  encrypts :sso_client_secret

  validates :timezone, inclusion: { in: ->(_) { ActiveSupport::TimeZone.all.map(&:name) + [ "UTC" ] } }
  validates :standup_time, format: { with: /\A([01]\d|2[0-3]):[0-5]\d\z/, message: "must look like 00:30" }
  validates :same_squad_days, :cross_squad_days, numericality: { only_integer: true, in: 1..90 }
  validates :llm_provider, inclusion: { in: LLM_PROVIDERS.keys }, allow_blank: true
  validates :embedding_provider, inclusion: { in: EMBEDDING_PROVIDERS.keys }, allow_blank: true
  validate :webhook_url_is_http
  validate :sso_is_complete, if: :sso_enabled?

  normalizes :sso_issuer, with: ->(value) { value.to_s.strip.presence }
  normalizes :sso_client_id, :sso_label, with: ->(value) { value.to_s.strip.presence }
  normalizes :sso_domains, with: ->(value) { value.to_s.downcase.split(/[\s,;]+/).map { |domain| domain.delete_prefix("@") }.compact_blank.uniq.join(", ").presence }

  normalizes :llm_provider, :llm_model, :llm_url, :embedding_provider, :embedding_model, :embedding_url, :webhook_url,
    with: ->(value) { value.to_s.strip.presence }

  def webhook_url_is_http
    return if webhook_url.blank?
    uri = URI.parse(webhook_url)
    errors.add(:webhook_url, "must be an http:// or https:// address") unless uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    errors.add(:webhook_url, "is not a valid address")
  end

  SSO_PRESETS = {
    "Google Workspace" => "https://accounts.google.com",
    "Microsoft Entra ID" => "https://login.microsoftonline.com/YOUR-TENANT-ID/v2.0"
  }.freeze

  def sso_ready? = sso_enabled? && sso_issuer.present? && sso_client_id.present? && sso_client_secret.present?
  def sso_button_label = "Sign in with #{sso_label.presence || "SSO"}"
  def sso_domain_list = sso_domains.to_s.split(", ")

  # Anyone whose verified email is in one of these domains may sign in and gets an account.
  # With no domains listed, single sign-on only works for people an admin has already added.
  def sso_domain_allowed?(email)
    sso_domain_list.include?(email.to_s.downcase.split("@").last)
  end

  def sso_is_complete
    errors.add(:sso_issuer, "is required for single sign-on") if sso_issuer.blank?
    errors.add(:sso_client_id, "is required for single sign-on") if sso_client_id.blank?
    errors.add(:sso_client_secret, "is required for single sign-on") if sso_client_secret.blank?
    return if sso_issuer.blank?

    uri = URI.parse(sso_issuer)
    local = %w[localhost 127.0.0.1].include?(uri.host)
    errors.add(:sso_issuer, "must be an https:// address") unless uri.is_a?(URI::HTTPS) || (uri.is_a?(URI::HTTP) && local)
    sso_domain_list.each do |domain|
      errors.add(:sso_domains, "contains #{domain}, which is not a domain like example.com") unless domain.match?(/\A[a-z0-9-]+(\.[a-z0-9-]+)+\z/)
    end
  rescue URI::InvalidURIError
    errors.add(:sso_issuer, "is not a valid address")
  end

  def self.current
    first || create!
  end

  def setup_complete? = setup_completed_at.present?

  def llm_configured?
    llm_provider.present? && (llm_provider == "ollama" || llm_api_key.present?)
  end

  def embeddings_configured?
    embedding_provider.present? && (embedding_provider == "ollama" || embedding_api_key.present?)
  end

  def resolved_llm_model = llm_model.presence || LLM_PROVIDERS.dig(llm_provider, :default_model)
  def resolved_embedding_model = embedding_model.presence || EMBEDDING_PROVIDERS.dig(embedding_provider, :default_model)

  def time_zone = ActiveSupport::TimeZone[timezone] || ActiveSupport::TimeZone["UTC"]

  # The calendar day in the company's timezone.
  def today = time_zone.today

  # When today's stand-up is due, in the company's timezone.
  def standup_due_at(date = today)
    hour, minute = standup_time.split(":").map(&:to_i)
    time_zone.local(date.year, date.month, date.day, hour, minute)
  end
end
