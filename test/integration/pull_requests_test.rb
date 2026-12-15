require "test_helper"

# Pull requests sent by CI as a second source of stand-up entries.
class PullRequestsTest < ActionDispatch::IntegrationTest
  setup do
    complete_setup!
    @omar = create_person("Omar", squad: "Teachers")
    @ahmed = create_person("Ahmed", squad: "Students")
    @school = create_repository("github.com/acme/school")
    @school.update!(source: "both")
    @headers = { "Authorization" => "Bearer #{@school.issue_token!}" }
    @payload = {
      provider: "github", number: 42, url: "https://github.com/acme/school/pull/42", state: "open",
      title: "Bulk import of teachers from a spreadsheet", description: "Admins upload an Excel sheet and see which rows failed.",
      source_branch: "feature/teachers-bulk-import", target_branch: "main", author_email: @omar.email_address, author_login: "omar-dev",
      commits: [ "Add Teachers::BulkImport", "Report row errors" ], files: [ "app/services/teachers/bulk_import.rb", "db/schema.rb" ],
      diff: "+class Teachers::BulkImport\n+  def call; end\n"
    }
  end

  def send_pr(headers: @headers, **changes)
    post "/api/v1/pull_requests", params: @payload.merge(changes), headers: headers, as: :json
  end

  test "a pull request becomes one entry for its author, updated on every push" do
    send_pr
    assert_response :created
    assert_equal "rules", response.parsed_body["summarized_by"]

    compact = Compact.sole
    assert_equal [ @omar, @school, "feature/teachers-bulk-import", "in_progress", nil ], [ compact.user, compact.repository, compact.branch, compact.status, compact.agent ]
    assert_equal "https://github.com/acme/school/pull/42", compact.pr_url
    assert_match "Bulk import of teachers", compact.product_summary
    assert_includes compact.files, "app/services/teachers/bulk_import.rb"
    assert_equal compact_url(compact), response.parsed_body["entry_url"]

    send_pr(title: "Bulk import of teachers and assistants")
    assert_equal 1, Compact.count
    assert_match "assistants", compact.reload.product_summary

    # A merge only changes the status: CI sends no diff then, and the entry keeps its text.
    post "/api/v1/pull_requests", params: { provider: "github", number: 42, state: "merged" }, headers: @headers, as: :json
    assert_response :created
    assert_equal [ "done", true ], [ compact.reload.status, compact.product_summary.include?("assistants") ]
  end

  test "the server's LLM writes the entry from the diff when one is configured" do
    llm = FakeLlm.new(answer: { "product_summary" => "Teachers can be imported in bulk.", "tech_summary" => "Adds Teachers::BulkImport.",
                                "artifacts" => [ "Teachers::BulkImport" ], "topics" => [ "bulk-upload" ] })
    result = PullRequests::Ingest.new(repository: @school, params: @payload, client: llm).call

    assert_equal "llm", result.summarized_by
    assert_equal [ "Teachers can be imported in bulk.", %w[Teachers::BulkImport], %w[bulk-upload] ],
                 [ result.compact.product_summary, result.compact.artifacts, result.compact.topics ]
    assert_match "class Teachers::BulkImport", llm.questions.first.to_s, "the diff is what the model reads"
  end

  test "overlap with someone else's work is reported in the response, without waiting for the nightly run" do
    create_compact(@ahmed, date: Setting.current.today, repository: @school, branch: "feature/students-bulk-upload",
                   product: "Bulk upload of students from a spreadsheet with a per-row error report",
                   files: [ "app/services/teachers/bulk_import.rb", "app/services/bulk_upload/importer.rb" ], topics: %w[bulk-upload teachers import])
    send_pr(files: [ "app/services/teachers/bulk_import.rb", "app/services/bulk_upload/importer.rb" ])

    alerts = response.parsed_body["alerts"]
    assert_equal 1, alerts.size
    assert_equal %w[Ahmed Omar], alerts.first["people"].sort
    assert_equal alert_url(Alert.sole), alerts.first["url"]

    send_pr(files: [ "app/services/teachers/bulk_import.rb", "app/services/bulk_upload/importer.rb" ])
    assert_equal 1, Alert.count, "the same pair is not raised twice"
  end

  test "matches the author by git identity, and says what to do when nobody matches" do
    send_pr(author_email: "12345+omar-dev@users.noreply.github.com", author_login: "stranger")
    assert_response :unprocessable_entity
    assert_equal "unknown_person", response.parsed_body["error"]
    assert_match "Git identities", response.parsed_body["message"]

    @omar.update!(git_identities: "Omar-Dev,  12345+omar-dev@users.noreply.github.com")
    send_pr(author_email: "12345+omar-dev@users.noreply.github.com", author_login: nil)
    assert_response :created
    send_pr(author_email: "other@example.com", author_login: "OMAR-DEV")
    assert_equal [ 1, @omar ], [ Compact.count, Compact.sole.user ]
  end

  test "closing a pull request without merging removes its entry and its open alerts" do
    create_compact(@ahmed, date: Setting.current.today, repository: @school, files: @payload[:files] + [ "app/models/teacher.rb" ], topics: %w[bulk-upload teachers])
    send_pr(files: @payload[:files] + [ "app/models/teacher.rb" ])
    assert_equal 1, Alert.count

    send_pr(state: "closed")
    assert_response :success
    assert response.parsed_body["removed"]
    assert_equal [ [ @ahmed.id ], 0 ], [ Compact.pluck(:user_id), Alert.count ]
  end

  test "each repository chooses where its entries come from" do
    agent = @omar.agents.create!(name: "Omar · Claude Code")
    agent_headers = { "Authorization" => "Bearer #{agent.plain_token}" }
    agent_entry = { session_id: "s-1", work_date: "2026-03-10", repository_remote: "github.com/acme/school", product_summary: "Work" }

    @school.update!(source: "agents")
    send_pr
    assert_response :unprocessable_entity
    assert_equal "pull_requests_disabled", response.parsed_body["error"]

    @school.update!(source: "pull_requests")
    send_pr
    assert_response :created
    post "/api/v1/compacts", params: agent_entry, headers: agent_headers, as: :json
    assert_equal "agents_disabled", response.parsed_body["error"]
    get "/api/v1/me", headers: agent_headers
    assert_empty response.parsed_body["repositories"], "the client skips the repository without summarising anything"
  end

  test "needs the repository token, and a removed pull request stays removed" do
    send_pr(headers: {})
    assert_response :unauthorized
    send_pr(headers: { "Authorization" => "Bearer #{@omar.agents.create!(name: "a").plain_token}" })
    assert_response :unauthorized

    send_pr
    Compacts::Withdraw.new(user: @omar, session_id: Compact.sole.session_id).call
    send_pr
    assert_equal "session_private", response.parsed_body["error"]
    assert_equal 0, Compact.count
  end

  test "an admin sets the source and a person's git identities in the browser" do
    admin = create_person("Boss", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }

    patch admin_repository_path(@school), params: { repository: { source: "pull_requests" } }
    assert_redirected_to admin_repositories_path
    assert_equal "pull_requests", @school.reload.source

    patch admin_user_path(@omar), params: { user: { git_identities: "omar-dev" } }
    assert_equal %w[omar-dev], @omar.reload.git_identity_list
  end
end
