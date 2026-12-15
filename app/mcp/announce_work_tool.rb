class AnnounceWorkTool < MCP::Tool
  extend ToolHelpers

  tool_name "announce_work"
  description "Announce what you are about to build so other agents see it today, before tonight's stand-up. " \
              "Call it after check_overlap, once the developer has confirmed the plan."
  input_schema(
    properties: {
      intent: { type: "string", description: "What will be built, in product terms" },
      approach: { type: "string", description: "The technical approach: classes, endpoints or tables you plan to add or change" },
      repository_remote: { type: "string", description: "Output of `git remote get-url origin`" },
      branch: { type: "string" },
      files: { type: "array", items: { type: "string" } },
      topics: { type: "array", items: { type: "string" }, description: "Short tags such as 'bulk-upload', 'permissions'" }
    },
    required: [ "intent" ]
  )

  def self.call(intent:, approach: nil, repository_remote: nil, branch: nil, files: [], topics: [], server_context:)
    today = Setting.current.today
    stream = [ repository_remote, branch ].compact_blank.join("#").presence || SecureRandom.hex(6)
    compact = Compacts::Ingest.new(agent: server_context[:agent], params: {
      session_id: "plan:#{server_context[:user].id}:#{stream}", work_date: today.iso8601, kind: "planned",
      repository_remote: repository_remote, branch: branch, product_summary: intent, tech_summary: approach,
      files: files, topics: topics
    }).call
    text("Announced (entry ##{compact.id}). Other agents will see it in check_overlap and in tonight's stand-up.")
  rescue Compacts::Ingest::Rejected => error
    text("Could not announce: #{error.message}")
  end
end
