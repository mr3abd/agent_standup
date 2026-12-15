# Strong parameters for the LLM part of the settings, shared by the wizard and the settings page.
module SettingParams
  LLM_KEYS = %i[llm_provider llm_model llm_url embedding_provider embedding_model embedding_url].freeze
  SECRET_KEYS = %i[llm_api_key embedding_api_key].freeze

  # Secret fields are shown empty; leaving one empty keeps the stored key.
  def self.llm(params)
    permitted = params.require(:setting).permit(*LLM_KEYS, *SECRET_KEYS, :clear_llm_api_key, :clear_embedding_api_key)
    SECRET_KEYS.each do |key|
      permitted[key] = nil if permitted.delete(:"clear_#{key}") == "1"
      permitted.delete(key) if permitted.key?(key) && permitted[key] == ""
    end
    permitted
  end

  # Like the API keys, the client secret is shown empty and kept when left empty.
  def self.sso(params)
    permitted = params.require(:setting).permit(:sso_enabled, :sso_label, :sso_issuer, :sso_client_id, :sso_client_secret, :sso_domains, :sso_only, :sso_trust_unverified_email)
    permitted.delete(:sso_client_secret) if permitted[:sso_client_secret] == ""
    permitted
  end

  def self.general(params)
    params.require(:setting).permit(:company_name, :timezone, :standup_time, :same_squad_days, :cross_squad_days, :webhook_url)
  end
end
