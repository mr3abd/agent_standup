require "test_helper"

class ApiTest < ActionDispatch::IntegrationTest
  setup do
    complete_setup!
    @omar = create_person("Omar", squad: "Teachers")
    @agent = @omar.agents.create!(name: "Omar · Claude Code")
    @headers = { "Authorization" => "Bearer #{@agent.plain_token}" }
    @repository = create_repository("github.com/acme/school")
    @payload = {
      session_id: "s-1", work_date: "2026-03-10", repository_remote: "git@github.com:Acme/School.git", branch: "feature/teachers-import",
      product_summary: "Teachers can be imported in bulk.", tech_summary: "Added Teachers::BulkImport.",
      artifacts: [ "Teachers::BulkImport" ], files: [ "./app/services/teachers/bulk_import.rb" ], topics: [ "Bulk Upload" ], status: "done",
      pr_url: "https://github.com/acme/school/pull/7"
    }
  end

  test "rejects missing, wrong and revoked tokens" do
    get "/api/v1/me"
    assert_response :unauthorized

    get "/api/v1/me", headers: { "Authorization" => "Bearer asu_nope" }
    assert_response :unauthorized

    @agent.revoke!
    post "/api/v1/compacts", params: @payload, headers: @headers, as: :json
    assert_response :unauthorized
    assert_empty Compact.all
  end

  test "me lists the repositories the client may sync" do
    get "/api/v1/me", headers: @headers
    assert_response :success
    assert_equal [ "github.com/acme/school" ], response.parsed_body["repositories"]
    assert_equal "Teachers", response.parsed_body.dig("user", "squad")
  end

  test "stores a compact with its signals and marks the agent as synced" do
    assert_enqueued_with(job: EmbedCompactJob) do
      post "/api/v1/compacts", params: @payload, headers: @headers, as: :json
    end
    assert_response :created

    compact = Compact.sole
    assert_equal [ @omar, @repository, @omar.squad, @agent ], [ compact.user, compact.repository, compact.squad, compact.agent ]
    assert_equal [ "done", "feature/teachers-import", Date.new(2026, 3, 10) ], [ compact.status, compact.branch, compact.work_date ]
    assert_equal [ %w[app/services/teachers/bulk_import.rb], %w[Teachers::BulkImport], %w[bulk-upload] ], [ compact.files, compact.artifacts, compact.topics ]
    assert @agent.reload.synced?
  end

  test "pushing the same session and day again updates the entry" do
    post "/api/v1/compacts", params: @payload, headers: @headers, as: :json
    post "/api/v1/compacts", params: @payload.merge(tech_summary: "Now with row errors.", artifacts: [ "Teachers::RowError" ]), headers: @headers, as: :json
    assert_response :created

    compact = Compact.sole
    assert_equal "Now with row errors.", compact.tech_summary
    assert_equal %w[Teachers::RowError], compact.reload.artifacts
  end

  test "refuses work in a repository that is not registered" do
    post "/api/v1/compacts", params: @payload.merge(repository_remote: "git@github.com:omar/side-project.git"), headers: @headers, as: :json

    assert_response :unprocessable_entity
    assert_equal "repository_not_registered", response.parsed_body["error"]
    assert_empty Compact.all
  end

  test "another person cannot overwrite a session" do
    post "/api/v1/compacts", params: @payload, headers: @headers, as: :json
    other = create_person("Eve").agents.create!(name: "e")
    post "/api/v1/compacts", params: @payload.merge(product_summary: "hijacked"), headers: { "Authorization" => "Bearer #{other.plain_token}" }, as: :json

    assert_response :unprocessable_entity
    assert_equal "Teachers can be imported in bulk.", Compact.sole.product_summary
  end

  test "search finds other people's work, not my own" do
    ahmed = create_person("Ahmed", squad: "Students")
    create_compact(ahmed, date: Setting.current.today, repository: @repository, product: "Bulk upload of students from a spreadsheet", tech: "BulkUpload::Importer")
    create_compact(@omar, date: Setting.current.today, repository: @repository, product: "Bulk upload of teachers from a spreadsheet", tech: "Teachers::BulkImport")

    get "/api/v1/search", params: { q: "bulk upload spreadsheet" }, headers: @headers
    assert_response :success
    assert_equal [ "Ahmed" ], response.parsed_body["results"].map { |result| result["who"] }
  end

  test "briefing names active alerts and nearby work" do
    ahmed = create_person("Ahmed", squad: "Students")
    today = Setting.current.today
    mine = create_compact(@omar, date: today, repository: @repository)
    theirs = create_compact(ahmed, date: today, repository: @repository, branch: "feature/bulk-upload", tech: "Built BulkUpload::Importer")
    alert = Alert.create!(kind: "duplicate", scope: "cross_squad", title: "Ahmed and Omar both build bulk upload", fingerprint: "f", recommendation: "Share the importer.")
    alert.compacts << [ mine, theirs ]

    get "/api/v1/briefing", params: { repository_remote: "https://github.com/acme/school.git" }, headers: @headers
    text = response.parsed_body["text"]
    assert_includes text, "Ahmed and Omar both build bulk upload"
    assert_includes text, "Share the importer."
    assert_includes text, "Built BulkUpload::Importer"

    alert.update!(status: "resolved")
    get "/api/v1/briefing", params: { repository_remote: "github.com/acme/nothing" }, headers: @headers
    assert_equal "", response.parsed_body["text"]
  end

  test "serves the client script" do
    get "/client/agent-standup.js"
    assert_response :success
    assert_includes response.body, "Agent Stand-Up client"
  end
end
