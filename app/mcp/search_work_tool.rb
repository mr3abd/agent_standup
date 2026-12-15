class SearchWorkTool < MCP::Tool
  extend ToolHelpers

  tool_name "search_work"
  description "Search recent stand-up entries across all squads: who worked on what, and which classes, endpoints or tables they built."
  input_schema(
    properties: {
      query: { type: "string", description: "Words or a question, e.g. 'permissions refactor'" },
      squad: { type: "string", description: "Only this squad (name)" },
      days: { type: "integer", description: "How many days back to look (default: the cross-squad window)" }
    },
    required: [ "query" ]
  )

  def self.call(query:, squad: nil, days: nil, server_context:)
    squad_record = squad.present? ? Squad.where("lower(name) = ?", squad.downcase).first : nil
    return text("There is no squad named #{squad}. Squads: #{Squad.ordered.pluck(:name).join(", ")}") if squad.present? && squad_record.nil?

    results = Compacts::Search.new(query: query, days: days, squad: squad_record, limit: 12).call
    results.empty? ? text("Nothing found.") : text(describe(results))
  end
end
