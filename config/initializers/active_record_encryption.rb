# API keys saved in Settings are encrypted at rest. The keys are derived from
# secret_key_base so a fresh install needs no extra configuration.
generator = Rails.application.key_generator
derive = ->(label) { generator.generate_key("agent_standup/active_record_encryption/#{label}", 32).unpack1("H*") }

ActiveRecord::Encryption.configure(
  primary_key: derive.call("primary"),
  deterministic_key: derive.call("deterministic"),
  key_derivation_salt: derive.call("salt")
)
