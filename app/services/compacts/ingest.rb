# Accepts a compact pushed by an agent. Re-pushing the same session on the same day updates the entry.
module Compacts
  class Ingest
    class Rejected < StandardError
      attr_reader :code
      def initialize(code, message)
        @code = code
        super(message)
      end
    end

    def initialize(agent:, params:)
      @agent = agent
      @params = params.to_h.with_indifferent_access
    end

    def call
      if @agent.user.private_sessions.exists?(session_id: session_id)
        raise Rejected.new(:session_private, "This session was marked private and is not synced")
      end

      repository = find_repository
      if @agent.repository_id && repository&.id != @agent.repository_id
        raise Rejected.new(:wrong_repository, "This token only syncs #{@agent.repository.name}")
      end

      if repository && !repository.agents? && @params[:kind] != "planned"
        raise Rejected.new(:agents_disabled, "#{repository.name} takes its entries from pull requests, not from agents")
      end

      compact = Compact.find_or_initialize_by(session_id: session_id, work_date: work_date)
      if compact.persisted? && compact.user_id != @agent.user_id
        raise Rejected.new(:session_taken, "This session belongs to another person")
      end

      compact.assign_attributes(
        user: @agent.user, agent: @agent, squad_id: @agent.user.squad_id, repository: repository,
        branch: @params[:branch].to_s.strip.presence&.truncate(255),
        kind: @params[:kind].presence || "worked",
        status: @params[:status].presence || "in_progress",
        product_summary: @params[:product_summary].to_s.strip.truncate(4000),
        tech_summary: @params[:tech_summary].to_s.strip.truncate(6000),
        pr_url: @params[:pr_url].to_s.strip.presence&.truncate(500)
      )

      Compact.transaction do
        compact.save!
        compact.replace_signals(files: @params[:files], artifacts: @params[:artifacts], topics: @params[:topics])
        LinkPullRequest.new(compact).call
      end
      # Signals feed the embedding too, so refresh it even when only they changed.
      EmbedCompactJob.perform_later(compact.id) unless compact.saved_change_to_product_summary? || compact.saved_change_to_tech_summary?
      @agent.update_column(:last_synced_at, Time.current)
      compact
    rescue ActiveRecord::RecordInvalid => error
      raise Rejected.new(:invalid, error.record.errors.full_messages.to_sentence)
    end

    private
      def session_id
        @params[:session_id].to_s.strip.presence || raise(Rejected.new(:invalid, "session_id is required"))
      end

      def work_date
        Date.iso8601(@params[:work_date].to_s)
      rescue ArgumentError
        Setting.current.today
      end

      def find_repository
        remote = @params[:repository_remote].to_s
        if remote.blank?
          return nil if @params[:kind] == "planned"
          raise Rejected.new(:repository_missing, "repository_remote is required")
        end
        Repository.find_by_remote(remote) ||
          raise(Rejected.new(:repository_not_registered, "#{Repository.normalize_remote(remote)} is not a registered repository"))
      end
  end
end
