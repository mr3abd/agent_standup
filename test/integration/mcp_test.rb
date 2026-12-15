require "test_helper"

class McpTest < ActionDispatch::IntegrationTest
  setup do
    complete_setup!
    @omar = create_person("Omar", squad: "Teachers")
    @agent = @omar.agents.create!(name: "Omar · Claude Code")
    @repository = create_repository("github.com/acme/school")
    ahmed = create_person("Ahmed", squad: "Students")
    create_compact(ahmed, date: Setting.current.today, repository: @repository, branch: "feature/bulk-upload-students",
                   product: "Bulk upload of students from a spreadsheet", tech: "Built BulkUpload::Importer", artifacts: %w[BulkUpload::Importer],
                   files: %w[app/models/permission.rb])
  end

  def rpc(method, params = nil, token: @agent.plain_token)
    post "/mcp", params: { jsonrpc: "2.0", id: 1, method: method, params: params }.compact.to_json,
      headers: { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json", "Accept" => "application/json, text/event-stream" }
    response.parsed_body
  end

  def call_tool(name, arguments) = rpc("tools/call", { name: name, arguments: arguments }).dig("result", "content", 0, "text")

  test "requires an agent token" do
    rpc("tools/list", token: "asu_nope")
    assert_response :unauthorized
  end

  test "initializes and lists the three tools" do
    assert_equal "agent-standup", rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "1" } }).dig("result", "serverInfo", "name")
    assert_equal %w[announce_work check_overlap search_work], rpc("tools/list").dig("result", "tools").map { |tool| tool["name"] }.sort
  end

  test "check_overlap finds a teammate's work by wording and by file" do
    text = call_tool("check_overlap", { intent: "bulk upload of teachers from a spreadsheet" })
    assert_includes text, "Ahmed, Students"
    assert_includes text, "BulkUpload::Importer"

    text = call_tool("check_overlap", { intent: "tighten role checks", files: [ "app/models/permission.rb" ] })
    assert_includes text, "matched by same files"

    assert_includes call_tool("check_overlap", { intent: "kubernetes autoscaling" }), "No related work found"
  end

  test "search_work can be limited to a squad" do
    assert_includes call_tool("search_work", { query: "bulk upload spreadsheet", squad: "students" }), "Ahmed"
    assert_equal "Nothing found.", call_tool("search_work", { query: "bulk upload spreadsheet", squad: "Teachers" })
    assert_includes call_tool("search_work", { query: "x", squad: "Nope" }), "There is no squad named Nope"
  end

  test "announce_work registers a planned entry once per branch" do
    arguments = { intent: "Refunds for invoices", approach: "Refund model and POST /refunds", repository_remote: "git@github.com:acme/school.git", branch: "feature/refunds", topics: [ "refunds" ] }
    2.times { assert_includes call_tool("announce_work", arguments), "Announced" }

    planned = Compact.where(kind: "planned").sole
    assert_equal [ @omar, @repository, "feature/refunds", %w[refunds] ], [ planned.user, planned.repository, planned.branch, planned.topics ]

    assert_includes call_tool("announce_work", arguments.merge(repository_remote: "github.com/omar/private")), "not a registered repository"
  end
end
