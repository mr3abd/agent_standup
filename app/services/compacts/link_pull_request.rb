# Ties agent entries to the pull request they belong to, so the same work is one line of work
# (one alert, one item in Activity) even when the agent recorded a different branch name.
# The link is the pull request's address, which the agent notes when it opens or mentions it.
module Compacts
  class LinkPullRequest
    def initialize(compact)
      @compact = compact
    end

    def call
      return unless @compact.repository_id
      @compact.pull_request? ? adopt_agent_entries : join_pull_request
    end

    private
      def same_work = Compact.where(user_id: @compact.user_id, repository_id: @compact.repository_id).where.not(id: @compact.id)

      def adopt_agent_entries
        return if @compact.branch.blank? || address.blank?
        same_work.from_source("agent").where.not(pr_url: nil).each do |entry|
          move(entry, @compact.branch) if Compact.normalize_pr_url(entry.pr_url) == address
        end
      end

      def join_pull_request
        pull_request = address.present? && same_work.from_source("pull_request").find { |entry| Compact.normalize_pr_url(entry.pr_url) == address }
        move(@compact, pull_request ? pull_request.branch : nil)
      end

      def address = Compact.normalize_pr_url(@compact.pr_url)

      def move(entry, branch)
        branch = nil if branch == entry.branch
        return if entry.stream_branch == branch

        # Alerts are identified by the two lines of work they are between. This entry is changing
        # lines, so its open alerts would be left under the old identity: drop them and let the
        # next check raise them again under the right one.
        Alert.active.where(id: entry.alert_compacts.select(:alert_id)).destroy_all
        entry.update_columns(stream_branch: branch)
      end
  end
end
