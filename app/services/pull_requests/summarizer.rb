# Turns a pull request into a stand-up entry. The server's LLM reads the title, description,
# commit messages and diff; without an LLM the entry is built from the title and file names.
module PullRequests
  class Summarizer
    Summary = Struct.new(:product_summary, :tech_summary, :artifacts, :topics, :by, keyword_init: true)

    MAX_DIFF = 60_000

    SYSTEM = <<~PROMPT.freeze
      You write one entry for a daily stand-up between software teams, from a pull request.
      The entry is compared with other people's work to find duplicated or conflicting effort,
      so name concrete things. Answer with JSON:
      {
        "product_summary": "1-2 sentences: what changes for users or the business",
        "tech_summary": "2-4 sentences: what was built or changed, naming classes, endpoints, tables, jobs",
        "artifacts": ["names of classes, modules, endpoints, tables or jobs added or changed, at most 20"],
        "topics": ["2 to 6 short lowercase tags such as bulk-upload, permissions, invoices"]
      }
      Never copy secrets, keys or credentials from the diff into your answer.
    PROMPT

    def initialize(client: Llm::Client.new)
      @client = client
    end

    def call(pull_request)
      return fallback(pull_request) unless @client.chat_configured?

      answer = @client.chat_json(system: SYSTEM, user: describe(pull_request))
      Summary.new(
        product_summary: answer["product_summary"].to_s.strip.presence || pull_request[:title].to_s,
        tech_summary: answer["tech_summary"].to_s.strip,
        artifacts: Array(answer["artifacts"]).map(&:to_s).first(20),
        topics: Array(answer["topics"]).map(&:to_s).first(6),
        by: "llm"
      )
    rescue Llm::Error => error
      Rails.logger.warn("PullRequests::Summarizer fell back to the title: #{error.message}")
      fallback(pull_request)
    end

    private
      def describe(pull_request)
        <<~TEXT
          Title: #{pull_request[:title]}
          Branch: #{pull_request[:source_branch]} -> #{pull_request[:target_branch]}

          Description:
          #{pull_request[:description].to_s.truncate(4000)}

          Commit messages:
          #{Array(pull_request[:commits]).first(30).join("\n")}

          Files changed:
          #{Array(pull_request[:files]).first(200).join("\n")}

          Diff (may be cut short):
          #{pull_request[:diff].to_s.truncate(MAX_DIFF)}
        TEXT
      end

      def fallback(pull_request)
        commits = Array(pull_request[:commits]).first(8).join("; ")
        Summary.new(
          product_summary: [ pull_request[:title], pull_request[:description].to_s.squish.truncate(400).presence ].compact_blank.join(". "),
          tech_summary: commits.present? ? "Commits: #{commits}".truncate(1500) : "",
          artifacts: [],
          topics: pull_request[:source_branch].to_s.split("/").last.to_s.split(/[^a-z0-9]+/i).reject { |word| word.length < 4 || word.match?(/\A\d+\z/) }.first(4),
          by: "rules"
        )
      end
  end
end
