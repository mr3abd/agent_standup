class CheckOverlapTool < MCP::Tool
  extend ToolHelpers

  tool_name "check_overlap"
  description "Check whether someone else in the company already built, or is building, what you are about to work on. " \
              "Call this before starting a feature, a refactor, or any change to shared code. " \
              "Describe the intent in plain words; add the files you expect to change if you know them."
  input_schema(
    properties: {
      intent: { type: "string", description: "What you are about to build or change, e.g. 'bulk upload of teachers from a spreadsheet'" },
      files: { type: "array", items: { type: "string" }, description: "Repository-relative paths you expect to change" }
    },
    required: [ "intent" ]
  )

  def self.call(intent:, files: [], server_context:)
    results = Compacts::Search.new(query: intent, files: files, exclude_user: server_context[:user]).call
    if results.empty?
      text("No related work found in the last #{Setting.current.cross_squad_days} days. Safe to start. Consider calling announce_work so others see your plan.")
    else
      text("Related work by other people. Tell the developer about it before writing code, and prefer reusing what exists:\n\n#{describe(results)}")
    end
  end
end
