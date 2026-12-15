# Runs one stand-up: embeds what is missing, finds candidates, judges them,
# stores alerts, writes the digest and notifies.
module Standups
  class Runner
    def initialize(date:, setting: Setting.current, client: Llm::Client.new(setting), notify: true)
      @date = date
      @setting = setting
      @client = client
      @notify = notify
    end

    def call
      standup = Standup.find_or_initialize_by(date: @date)
      standup.update!(status: "running", started_at: Time.current, finished_at: nil, error: nil)

      embed_missing
      candidates = Alerts::CandidateFinder.new(date: @date, setting: @setting).call
      counts = store_alerts(standup, candidates)

      standup.update!(
        status: "completed", finished_at: Time.current,
        stats: counts.merge(stats_for_day).merge("candidates" => candidates.size, "judged_by" => @client.chat_configured? ? "llm" : "heuristic")
      )
      standup.update!(digest: Digest.new(standup).to_markdown)
      StandupNotifier.new(standup).deliver if @notify
      standup
    rescue StandardError => error
      standup&.update(status: "failed", finished_at: Time.current, error: "#{error.class}: #{error.message}".truncate(1000)) if standup&.persisted?
      raise
    end

    private
      # Entries pushed since the embedding provider was set up, or whose job has not run yet.
      def embed_missing
        return unless @client.embeddings_configured?

        Compact.includes(:signals).since(@date - @setting.cross_squad_days)
          .where("embedding IS NULL OR embedding_model IS DISTINCT FROM ?", @client.embedding_model)
          .find_each { |compact| EmbedCompactJob.embed(compact, client: @client) }
      rescue Llm::Error => error
        Rails.logger.warn("Stand-up continues without some embeddings: #{error.message}")
      end

      def store_alerts(standup, candidates)
        Alerts::Recorder.new(client: @client).call(candidates, standup: standup).counts
      end

      def stats_for_day
        synced = Compact.on(@date).distinct.pluck(:user_id)
        expected = User.where(id: Agent.active.select(:user_id)).pluck(:id)
        { "compacts" => Compact.on(@date).count, "people_synced" => synced.size, "missing_user_ids" => expected - synced }
      end
  end
end
