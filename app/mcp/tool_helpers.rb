module ToolHelpers
  def text(value) = MCP::Tool::Response.new([ { type: "text", text: value } ])

  def describe(results)
    results.map do |result|
      compact = result.compact
      who = [ compact.user.name, compact.squad&.name ].compact.join(", ")
      where = [ compact.repository&.name, compact.branch ].compact_blank.join(" @ ")
      lines = [ "- #{who} · #{compact.work_date} · #{compact.kind == "planned" ? "planned" : compact.status.humanize.downcase} · #{where} (matched by #{result.via})" ]
      lines << "  Product: #{compact.product_summary}" if compact.product_summary.present?
      lines << "  Tech: #{compact.tech_summary}" if compact.tech_summary.present?
      lines << "  Built: #{compact.artifacts.first(12).join(", ")}" if compact.artifacts.any?
      lines << "  PR: #{compact.pr_url}" if compact.pr_url.present?
      lines.join("\n")
    end.join("\n")
  end
end
