# Posts the result of a stand-up to the configured webhook.
# Slack incoming webhooks get a plain text message; any other URL gets the text plus structured alerts,
# so filters (by kind, severity, squad) can be built on top later.
class StandupNotifier
  def initialize(standup, setting: Setting.current)
    @standup = standup
    @setting = setting
  end

  def alerts
    @alerts ||= @standup.alerts.needing_attention.by_priority.includes(compacts: %i[user squad]).to_a
  end

  def deliver
    return false if @setting.webhook_url.blank? || alerts.empty?

    uri = URI.parse(@setting.webhook_url)
    body = slack?(uri) ? { text: text } : payload
    response = Faraday.post(uri.to_s, JSON.generate(body), "Content-Type" => "application/json") { |request| request.options.timeout = 10 }
    Rails.logger.warn("Stand-up webhook answered #{response.status}") unless response.success?
    response.success?
  rescue StandardError => error
    Rails.logger.warn("Stand-up webhook failed: #{error.class}: #{error.message}")
    false
  end

  def payload
    { event: "standup.completed", date: @standup.date.iso8601, text: text, stats: @standup.stats.except("missing_user_ids"), alerts: alerts.map(&:as_brief) }
  end

  def text
    lines = [ "*Agent stand-up for #{@standup.date.to_fs(:long)}:* #{alerts.size} active #{"alert".pluralize(alerts.size)}" ]
    alerts.first(15).each do |alert|
      lines << "• [#{alert.severity}] #{alert.kind_label}: #{alert.title}"
    end
    lines << "…and #{alerts.size - 15} more" if alerts.size > 15
    lines.join("\n")
  end

  private
    def slack?(uri) = uri.host.to_s.end_with?("slack.com")
end
