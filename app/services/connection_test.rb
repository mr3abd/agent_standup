# "Test connection" for the LLM and embedding providers.
class ConnectionTest
  Result = Struct.new(:name, :ok, :message)

  def initialize(setting)
    @setting = setting
    @client = Llm::Client.new(setting)
  end

  def results
    [ chat, embedding ].compact
  end

  private
    def chat
      return unless @setting.llm_provider.present?

      answer = @client.chat(system: "You are a connection test.", user: "Reply with the single word: ok")
      Result.new("LLM", true, "#{@setting.resolved_llm_model} answered: #{answer.squish.truncate(60)}")
    rescue Llm::Error => error
      Result.new("LLM", false, error.message)
    end

    def embedding
      return unless @setting.embedding_provider.present?

      vector = @client.embed("connection test")
      Result.new("Embeddings", true, "#{@setting.resolved_embedding_model} returned a #{vector.size}-dimension vector")
    rescue Llm::Error => error
      Result.new("Embeddings", false, error.message)
    end
end
