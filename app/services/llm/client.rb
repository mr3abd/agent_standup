# The only place that talks to langchainrb. Everything else asks this class for
# a chat answer or an embedding and does not care which provider is configured.
module Llm
  class Client
    MAX_TOKENS = 2000

    def initialize(setting = Setting.current)
      @setting = setting
    end

    def chat_configured? = @setting.llm_configured?
    def embeddings_configured? = @setting.embeddings_configured?
    def embedding_model = @setting.resolved_embedding_model

    # Returns the model's text answer.
    def chat(system:, user:)
      raise NotConfigured, "No LLM provider is configured" unless chat_configured?

      model = @setting.resolved_llm_model
      response = wrap do
        case @setting.llm_provider
        when "anthropic"
          chat_llm.chat(model: model, max_tokens: MAX_TOKENS, system: system, messages: [ { role: "user", content: user } ])
        when "google_gemini"
          chat_llm.chat(model: model, system: system, messages: [ { role: "user", parts: [ { text: user } ] } ])
        else
          chat_llm.chat(model: model, messages: [ { role: "system", content: system }, { role: "user", content: user } ])
        end
      end
      response.chat_completion.to_s
    end

    # Asks for JSON and parses it, tolerating code fences and surrounding prose.
    def chat_json(system:, user:)
      text = chat(system: "#{system}\n\nAnswer with one JSON object and nothing else.", user: user)
      json = text[/\{.*\}/m] or raise Error, "The model did not return JSON"
      JSON.parse(json)
    rescue JSON::ParserError => error
      raise Error, "The model returned invalid JSON: #{error.message}"
    end

    # Returns an array of floats.
    def embed(text)
      raise NotConfigured, "No embedding provider is configured" unless embeddings_configured?

      vector = wrap { embedding_llm.embed(text: text.to_s.truncate(8000), model: embedding_model).embedding }
      raise Error, "The embedding provider returned no vector" if vector.blank?
      vector
    end

    private
      def chat_llm
        @chat_llm ||= build(@setting.llm_provider, @setting.llm_api_key, @setting.llm_url)
      end

      def embedding_llm
        @embedding_llm ||= build(@setting.embedding_provider, @setting.embedding_api_key, @setting.embedding_url)
      end

      def build(provider, api_key, url)
        case provider
        when "anthropic"
          # temperature: nil leaves sampling to the model; newer Claude models reject an explicit value.
          Langchain::LLM::Anthropic.new(api_key: api_key, default_options: { temperature: nil })
        when "openai"
          Langchain::LLM::OpenAI.new(api_key: api_key, llm_options: url.present? ? { uri_base: url } : {})
        when "deepseek"
          # DeepSeek speaks the OpenAI chat API, so it reuses the OpenAI client with another base URL.
          Langchain::LLM::OpenAI.new(api_key: api_key, llm_options: { uri_base: url.presence || Setting::DEEPSEEK_URL })
        when "google_gemini"
          Langchain::LLM::GoogleGemini.new(api_key: api_key)
        when "ollama"
          Langchain::LLM::Ollama.new(url: url.presence || "http://localhost:11434", api_key: api_key.presence)
        else
          raise NotConfigured, "Unknown provider #{provider.inspect}"
        end
      end

      # Providers raise many different error classes; callers only need one.
      def wrap
        yield
      rescue Error
        raise
      rescue StandardError => error
        raise Error, "#{error.class.name.demodulize}: #{error.message.to_s.truncate(300)}"
      end
  end
end
