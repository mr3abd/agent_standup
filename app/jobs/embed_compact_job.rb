# Stores a pgvector embedding for a compact so similar work can be found even when it is worded differently.
class EmbedCompactJob < ApplicationJob
  queue_as :default
  retry_on Llm::Error, wait: :polynomially_longer, attempts: 4

  def perform(compact_id)
    compact = Compact.includes(:signals).find_by(id: compact_id) or return
    self.class.embed(compact)
  end

  def self.embed(compact, client: Llm::Client.new)
    return false unless client.embeddings_configured?

    vector = client.embed(compact.text_for_embedding)
    compact.update_columns(embedding: vector, embedding_model: client.embedding_model)
    true
  end
end
