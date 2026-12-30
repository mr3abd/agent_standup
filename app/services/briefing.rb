# The short note an agent reads at the start of a session: alerts that involve its developer,
# and what other people recently did in the same repository.
class Briefing
  RECENT_DAYS = 5

  def initialize(user:, repository: nil, branch: nil)
    @user = user
    @repository = repository
    @branch = branch
  end

  def alerts
    @alerts ||= Alert.needing_attention.for_user(@user.id).by_priority.includes(compacts: %i[user squad repository signals]).limit(5).to_a
  end

  def nearby
    return [] unless @repository

    @nearby ||= Compact.includes(:user, :squad, :signals).where(repository: @repository).where.not(user_id: @user.id)
      .since(Setting.current.today - RECENT_DAYS).recent_first.limit(8).to_a
  end

  def to_text
    return "" if alerts.empty? && nearby.empty?

    lines = [ "Agent stand-up briefing for #{@user.name}:" ]
    if alerts.any?
      lines << "" << "Open alerts that involve your work. Raise these with the developer before building on the affected area:"
      alerts.each do |alert|
        lines << "- [#{alert.severity}] #{alert.kind_label}: #{alert.title}"
        lines << "  #{alert.explanation}" if alert.explanation.present?
        lines << "  Next step: #{alert.recommendation}" if alert.recommendation.present?
      end
    end
    if nearby.any?
      lines << "" << "Recent work by others in #{@repository.name} (reuse it instead of rebuilding, and avoid colliding with it):"
      nearby.each do |compact|
        who = [ compact.user.name, compact.squad&.name ].compact.join(", ")
        lines << "- #{who} on #{compact.branch.presence || "unknown branch"} (#{compact.work_date}): #{compact.tech_summary.presence || compact.product_summary}"
      end
    end
    lines << "" << "Before starting a new feature, call the agent-standup check_overlap tool with what you are about to build."
    lines.join("\n")
  end
end
