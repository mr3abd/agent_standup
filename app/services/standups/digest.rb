# The written summary of one stand-up: alerts first, then what each squad did.
module Standups
  class Digest
    def initialize(standup)
      @standup = standup
    end

    def to_markdown
      lines = [ "# Stand-up for #{@standup.date.to_fs(:long)}", "" ]
      lines << "#{@standup.stat(:compacts)} entries from #{@standup.stat(:people_synced)} people. " \
               "#{@standup.stat(:alerts_new)} new alerts, #{@standup.stat(:alerts_updated)} seen again."
      lines << ""

      alerts = @standup.alerts.needing_attention.by_priority.includes(compacts: %i[user squad])
      if alerts.any?
        lines << "## Alerts"
        alerts.each do |alert|
          lines << "- **[#{alert.severity}] #{alert.kind_label}:** #{alert.title} (#{alert.scope_label.downcase})"
          lines << "  #{alert.recommendation}" if alert.recommendation.present?
        end
        lines << ""
      end

      entries = @standup.compacts.includes(:user, :squad, :repository).order(:id).group_by { |compact| compact.squad&.name || "No squad" }
      entries.sort.each do |squad, compacts|
        lines << "## #{squad}"
        compacts.group_by(&:user).each do |user, mine|
          lines << "**#{user.name}**"
          Compact.grouped(mine).each do |group|
            compact = group.headline
            where = [ compact.repository&.name, compact.branch ].compact_blank.join(" @ ")
            lines << "- #{compact.product_summary.presence || compact.tech_summary}#{" (#{where})" if where.present?}"
            lines << "  - Tech: #{compact.tech_summary}" if compact.product_summary.present? && compact.tech_summary.present?
            lines << "  - Pull request: #{compact.pr_url}" if compact.pull_request? && compact.pr_url.present?
            lines << "  - Includes #{group.others.size} agent #{"session".pluralize(group.others.size)} on the same work" if group.others.any?
          end
        end
        lines << ""
      end

      missing = User.where(id: @standup.stats["missing_user_ids"]).ordered.pluck(:name)
      lines << "_No sync from: #{missing.join(", ")}_" if missing.any?
      lines.join("\n").strip
    end
  end
end
