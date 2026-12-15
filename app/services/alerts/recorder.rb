# Judges candidates and stores the ones that are real overlaps as alerts.
# Used by the nightly stand-up and by the check that runs when a pull request arrives.
module Alerts
  class Recorder
    Result = Struct.new(:counts, :alerts)

    def initialize(client: Llm::Client.new)
      @judge = Judge.new(client: client)
    end

    def call(candidates, standup: nil)
      counts = { "alerts_new" => 0, "alerts_updated" => 0, "suppressed" => 0, "not_overlaps" => 0 }
      alerts = []

      candidates.each do |candidate|
        existing = Alert.find_by(fingerprint: candidate.fingerprint)
        # Someone already resolved or dismissed this pair: do not raise it again.
        if existing && !existing.active?
          counts["suppressed"] += 1
          next
        end

        verdict = @judge.call(candidate)
        if verdict.nil?
          counts["not_overlaps"] += 1
          next
        end

        alert = existing || Alert.new(fingerprint: candidate.fingerprint, status: "open")
        counts[existing ? "alerts_updated" : "alerts_new"] += 1
        attributes = {
          scope: candidate.scope, last_seen_at: Time.current,
          kind: verdict.kind, severity: verdict.severity, title: verdict.title,
          explanation: verdict.explanation, recommendation: verdict.recommendation, judged_by: verdict.judged_by
        }
        attributes[:standup] = standup if standup
        alert.update!(attributes)
        rows = candidate.compacts.map { |compact| { alert_id: alert.id, compact_id: compact.id } }
        AlertCompact.insert_all(rows, unique_by: %i[alert_id compact_id])
        alerts << alert
      end
      Result.new(counts, alerts)
    end
  end
end
