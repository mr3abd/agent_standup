# Finds recent work that looks like a question or an intent, e.g. "bulk upload for teachers".
# Uses pgvector when an embedding provider is configured, otherwise keyword and trigram matching.
module Compacts
  class Search
    Result = Struct.new(:compact, :score, :via)

    def initialize(query:, days: nil, exclude_user: nil, squad: nil, files: [], limit: 8, client: Llm::Client.new)
      @query = query.to_s.squish
      @days = (days.presence || Setting.current.cross_squad_days).to_i.clamp(1, 90)
      @exclude_user = exclude_user
      @squad = squad
      @files = Array(files).filter_map { |file| CompactSignal.normalize("file", file) }
      @limit = limit.to_i.clamp(1, 25)
      @client = client
    end

    def call
      found = {}
      (semantic + keyword + by_files).each do |result|
        current = found[result.compact.id]
        found[result.compact.id] = result if current.nil? || result.score > current.score
      end
      found.values.sort_by { |result| -result.score }.first(@limit)
    end

    private
      def scope
        relation = Compact.includes(:user, :squad, :repository, :signals).since(Setting.current.today - @days)
        relation = relation.where.not(user_id: @exclude_user.id) if @exclude_user
        relation = relation.where(squad_id: @squad.id) if @squad
        relation
      end

      def semantic
        return [] if @query.blank? || !@client.embeddings_configured?

        vector = @client.embed(@query)
        scope.where(embedding_model: @client.embedding_model)
          .nearest_neighbors(:embedding, vector, distance: "cosine").first(@limit)
          .map { |compact| Result.new(compact, (1 - compact.neighbor_distance).round(3), "meaning") }
          .select { |result| result.score >= 0.3 }
      rescue Llm::Error => error
        Rails.logger.warn("Compacts::Search embedding failed: #{error.message}")
        []
      end

      def keyword
        return [] if @query.blank?

        text = "(compacts.product_summary || ' ' || compacts.tech_summary)"
        quoted = Compact.connection.quote(@query)
        scope.select("compacts.*, word_similarity(#{quoted}, #{text}) AS keyword_score")
          .where("word_similarity(#{quoted}, #{text}) > 0.3")
          .order(Arel.sql("keyword_score DESC")).limit(@limit)
          .map { |compact| Result.new(compact, (compact.keyword_score * 0.8).round(3), "keywords") }
      end

      def by_files
        return [] if @files.empty?

        scope.joins(:signals).where(compact_signals: { kind: "file", value: @files }).distinct.limit(@limit)
          .map { |compact| Result.new(compact, 0.9, "same files") }
      end
  end
end
