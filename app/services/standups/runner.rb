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
        counts = { "alerts_new" => 0, "alerts_updated" => 0, "suppressed" => 0, "not_overlaps" => 0 }
        judge = Alerts::Judge.new(client: @client)

        candidates.each do |candidate|
          existing = Alert.find_by(fingerprint: candidate.fingerprint)
          # Someone already resolved or dismissed this pair: do not raise it again.
          if existing && !existing.active?
            counts["suppressed"] += 1
            next
          end

          verdict = judge.call(candidate)
          if verdict.nil?
            counts["not_overlaps"] += 1
            next
          end

          alert = existing || Alert.new(fingerprint: candidate.fingerprint, status: "open")
          counts[existing ? "alerts_updated" : "alerts_new"] += 1
          alert.update!(
            standup: standup, scope: candidate.scope, last_seen_at: Time.current,
            kind: verdict.kind, severity: verdict.severity, title: verdict.title,
            explanation: verdict.explanation, recommendation: verdict.recommendation, judged_by: verdict.judged_by
          )
          rows = candidate.compacts.map { |compact| { alert_id: alert.id, compact_id: compact.id } }
          AlertCompact.insert_all(rows, unique_by: %i[alert_id compact_id])
        end
        counts
      end

      def stats_for_day
        synced = Compact.on(@date).distinct.pluck(:user_id)
        expected = User.where(id: Agent.active.select(:user_id)).pluck(:id)
        { "compacts" => Compact.on(@date).count, "people_synced" => synced.size, "missing_user_ids" => expected - synced }
      end
  end
end
