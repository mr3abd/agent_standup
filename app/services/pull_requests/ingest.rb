# Accepts a pull request sent by CI: finds its author, writes or updates one entry for it, and
# checks it against other people's work straight away instead of waiting for the nightly run.
module PullRequests
  class Ingest
    Result = Struct.new(:compact, :alerts, :summarized_by, :removed, keyword_init: true)
    Rejected = Compacts::Ingest::Rejected

    def initialize(repository:, params:, client: Llm::Client.new)
      @repository = repository
      @params = params.to_h.with_indifferent_access
      @client = client
    end

    def call
      raise Rejected.new(:pull_requests_disabled, "#{@repository.name} is not set to take entries from pull requests") unless @repository.pull_requests?
      number = @params[:number].to_s[/\d+/] or raise Rejected.new(:invalid, "number is required")
      session_id = "pr:#{@repository.id}:#{number}"
      existing = Compact.find_by(session_id: session_id)
      # Closed without merging: the work was dropped, so it should stop raising alerts.
      return withdraw(existing) if @params[:state].to_s == "closed"
      # Merged: the entry written while the pull request was open stands; only its status changes.
      if @params[:state].to_s == "merged" && existing
        existing.update!(status: "done")
        return Result.new(compact: existing, alerts: [], summarized_by: nil, removed: false)
      end
      raise Rejected.new(:invalid, "title is required") if @params[:title].blank?

      user = User.find_by_git(email: @params[:author_email], login: @params[:author_login]) ||
             raise(Rejected.new(:unknown_person, "No person matches #{[ @params[:author_email], @params[:author_login] ].compact_blank.join(" or ").presence || "this author"}. " \
                                                 "Add it to their Git identities under Admin > People."))
      raise Rejected.new(:session_private, "This pull request was removed from the stand-up and marked private") if user.private_sessions.exists?(session_id: session_id)

      compact = existing || Compact.new(session_id: session_id)

      summary = Summarizer.new(client: @client).call(@params)
      Compact.transaction do
        compact.update!(
          user: user, squad_id: user.squad_id, repository: @repository, agent: nil, work_date: Setting.current.today, kind: "worked",
          status: @params[:state].to_s == "merged" ? "done" : "in_progress",
          branch: @params[:source_branch].to_s.strip.presence&.truncate(255), pr_url: @params[:url].to_s.strip.presence&.truncate(500),
          product_summary: summary.product_summary.to_s.truncate(4000), tech_summary: summary.tech_summary.to_s.truncate(6000)
        )
        compact.replace_signals(files: Array(@params[:files]).first(Compact::MAX_SIGNALS_PER_KIND), artifacts: summary.artifacts, topics: summary.topics)
        Compacts::LinkPullRequest.new(compact).call
      end

      Result.new(compact: compact, alerts: check(compact), summarized_by: summary.by, removed: false)
    rescue ActiveRecord::RecordInvalid => error
      raise Rejected.new(:invalid, error.record.errors.full_messages.to_sentence)
    end

    private
      def check(compact)
        EmbedCompactJob.embed(compact, client: @client)
        candidates = Alerts::CandidateFinder.new(date: compact.work_date).call.select { |candidate| candidate.compacts.include?(compact) }
        Alerts::Recorder.new(client: @client).call(candidates).alerts
      rescue Llm::Error => error
        Rails.logger.warn("Pull request check skipped: #{error.message}")
        []
      end

      def withdraw(compact)
        if compact
          Alert.active.where(id: compact.alert_compacts.select(:alert_id)).destroy_all
          compact.destroy!
        end
        Result.new(compact: nil, alerts: [], summarized_by: nil, removed: compact.present?)
      end
  end
end
