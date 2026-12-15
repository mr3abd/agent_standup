# Second pass of the stand-up: decides whether a candidate is a real overlap and how to describe it.
# Uses the configured LLM; without one (or if it fails) a simple rule-based verdict is used instead,
# so the product still works before any API key is added.
module Alerts
  class Judge
    Verdict = Struct.new(:kind, :severity, :title, :explanation, :recommendation, :judged_by, keyword_init: true)

    HEURISTIC_MIN_SCORE = 6.0

    SYSTEM = <<~PROMPT
      You run the daily stand-up between AI coding agents in a software company. Each entry is a short summary
      of what one developer's agent did in one session. You are shown the entries of two different developers
      whose work looks related. Decide whether they need to know about each other before their pull requests meet.

      Kinds:
      - duplicate: both are building the same capability (even for different models or screens) and one implementation should be shared.
      - conflict: both are changing the same code, schema or behaviour in ways that will collide or contradict each other.
      - dependency: one person's work depends on, or will be broken by, what the other is changing.
      - reusable: one already built something the other could use instead of writing it again.

      Severity: high = work is being thrown away or will break on merge; medium = worth a conversation this week; low = good to know.
      Touching the same area is not enough. If their work is unrelated in practice, answer {"overlap": false}.

      Otherwise answer:
      {"overlap": true, "kind": "...", "severity": "...", "title": "one line naming both people and the thing",
       "explanation": "2-4 sentences: what each is doing and where exactly they meet",
       "recommendation": "1-2 sentences: the concrete next step and who should take it"}
    PROMPT

    def initialize(client: Llm::Client.new)
      @client = client
    end

    # Returns a Verdict, or nil when the candidate is not worth an alert.
    def call(candidate)
      return heuristic(candidate) unless @client.chat_configured?

      answer = @client.chat_json(system: SYSTEM, user: describe(candidate))
      return nil unless answer["overlap"] == true

      Verdict.new(
        kind: Alert::KINDS.key?(answer["kind"]) ? answer["kind"] : "duplicate",
        severity: Alert::SEVERITIES.include?(answer["severity"]) ? answer["severity"] : "medium",
        title: answer["title"].to_s.squish.presence&.truncate(200) || default_title(candidate),
        explanation: answer["explanation"].to_s.strip,
        recommendation: answer["recommendation"].to_s.strip,
        judged_by: "llm"
      )
    rescue Llm::Error => error
      Rails.logger.warn("Alerts::Judge fell back to rules: #{error.message}")
      heuristic(candidate)
    end

    private
      def describe(candidate)
        <<~TEXT
          Signals found automatically:
          - shared files: #{list(candidate.shared_files)}
          - shared classes/endpoints/tables: #{list(candidate.shared_artifacts)}
          - shared topics: #{list(candidate.shared_topics)}
          - text similarity: #{candidate.similarity}
          - squads: #{candidate.same_squad? ? "same squad" : "different squads"}

          Developer A:
          #{entries(candidate.side_a)}

          Developer B:
          #{entries(candidate.side_b)}
        TEXT
      end

      def entries(compacts) = compacts.map { |compact| JSON.generate(compact.as_brief) }.join("\n")
      def list(values) = values.any? ? values.first(15).join(", ") : "none"

      def heuristic(candidate)
        return nil if candidate.score < HEURISTIC_MIN_SCORE

        kind =
          if candidate.shared_files.any? then "conflict"
          elsif candidate.shared_artifacts.any? || candidate.similarity >= CandidateFinder::SIMILARITY_THRESHOLD then "duplicate"
          else "reusable"
          end
        severity = candidate.score >= 14 ? "high" : candidate.score >= 8 ? "medium" : "low"

        Verdict.new(
          kind: kind, severity: severity, title: default_title(candidate),
          explanation: heuristic_explanation(candidate),
          recommendation: "#{names(candidate).join(" and ")} should compare notes before either pull request is merged.",
          judged_by: "heuristic"
        )
      end

      def names(candidate) = [ candidate.side_a.first.user.name, candidate.side_b.first.user.name ]

      def default_title(candidate)
        subject = candidate.shared_artifacts.first || candidate.shared_topics.first || candidate.shared_files.first || "related work"
        "#{names(candidate).join(" and ")} are both working on #{subject}"
      end

      def heuristic_explanation(candidate)
        parts = []
        parts << "Both touched #{candidate.shared_artifacts.first(5).join(", ")}." if candidate.shared_artifacts.any?
        parts << "Both changed #{candidate.shared_files.first(5).join(", ")}." if candidate.shared_files.any?
        parts << "Shared topics: #{candidate.shared_topics.first(6).join(", ")}." if candidate.shared_topics.any?
        parts << "Their summaries are #{(candidate.similarity * 100).round}% similar." if candidate.similarity >= CandidateFinder::SIMILARITY_THRESHOLD
        parts << "Found by matching rules, not reviewed by an LLM. Add an LLM provider in Settings for a real assessment."
        parts.join(" ")
      end
  end
end
