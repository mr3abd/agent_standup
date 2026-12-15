require "test_helper"

# Repo mode: a token shared by a repository, with the developer named by their git email.
class RepoModeTest < ActionDispatch::IntegrationTest
  setup do
    complete_setup!
    @omar = create_person("Omar", squad: "Teachers")
    @school = create_repository("github.com/acme/school")
    @mobile = create_repository("github.com/acme/mobile")
    @token = @school.issue_token!
    @payload = { session_id: "cloud-1", work_date: "2026-03-10", repository_remote: "https://github.com/acme/school", branch: "feature/x",
                 product_summary: "Teachers can be imported in bulk.", tech_summary: "Added Teachers::BulkImport." }
  end

  def headers(email = @omar.email_address, token = @token)
    { "Authorization" => "Bearer #{token}", "X-Agent-Standup-Email" => email }.compact
  end

  test "syncs as the person whose git email was sent, through their own agent for that repository" do
    post "/api/v1/compacts", params: @payload, headers: headers(" #{@omar.email_address.upcase} "), as: :json
    assert_response :created

    compact = Compact.sole
    assert_equal [ @omar, @school, @school ], [ compact.user, compact.repository, compact.agent.repository ]
    assert_equal "Omar · Claude Code · acme/school", compact.agent.name

    post "/api/v1/compacts", params: @payload.merge(session_id: "cloud-2"), headers: headers, as: :json
    assert_equal 1, @omar.agents.count, "the same agent is reused"

    get "/api/v1/me", headers: headers
    assert_equal [ "github.com/acme/school" ], response.parsed_body["repositories"]
  end

  test "needs a known email" do
    post "/api/v1/compacts", params: @payload, headers: headers(nil), as: :json
    assert_response :unprocessable_entity
    assert_equal "email_required", response.parsed_body["error"]

    post "/api/v1/compacts", params: @payload, headers: headers("stranger@example.com"), as: :json
    assert_response :forbidden
    assert_equal "unknown_person", response.parsed_body["error"]
    assert_empty Compact.all
    assert_equal 0, Agent.count
  end

  test "only syncs its own repository" do
    post "/api/v1/compacts", params: @payload.merge(repository_remote: "github.com/acme/mobile"), headers: headers, as: :json

    assert_response :unprocessable_entity
    assert_equal "wrong_repository", response.parsed_body["error"]
  end

  test "an admin can block one person, or the whole token" do
    post "/api/v1/compacts", params: @payload, headers: headers, as: :json
    @omar.agents.sole.revoke!
    post "/api/v1/compacts", params: @payload.merge(session_id: "cloud-2"), headers: headers, as: :json
    assert_response :unauthorized

    sara = create_person("Sara", squad: "Payments")
    post "/api/v1/compacts", params: @payload.merge(session_id: "cloud-3"), headers: headers(sara.email_address), as: :json
    assert_response :created

    @school.revoke_token!
    post "/api/v1/compacts", params: @payload.merge(session_id: "cloud-4"), headers: headers(sara.email_address), as: :json
    assert_response :unauthorized
  end

  test "a replaced token stops working and a repository agent's own token never works" do
    post "/api/v1/compacts", params: @payload, headers: headers, as: :json
    new_token = @school.issue_token!

    get "/api/v1/me", headers: headers
    assert_response :unauthorized
    get "/api/v1/me", headers: headers(@omar.email_address, new_token)
    assert_response :success
    assert_nil Agent.personal.authenticate(@omar.agents.sole.send(:issue_token))
  end

  test "can only take back sessions synced in its repository" do
    personal = @omar.agents.create!(name: "Omar · Claude Code")
    post "/api/v1/compacts", params: @payload.merge(session_id: "local-1", repository_remote: "github.com/acme/mobile"),
                             headers: { "Authorization" => "Bearer #{personal.plain_token}" }, as: :json
    post "/api/v1/compacts", params: @payload, headers: headers, as: :json

    post "/api/v1/private_sessions", params: { session_id: "local-1" }, headers: headers, as: :json
    assert_response :forbidden
    post "/api/v1/private_sessions", params: { session_id: "cloud-1" }, headers: headers, as: :json
    assert_response :success
    assert_equal %w[local-1], Compact.pluck(:session_id)
  end

  test "the MCP endpoint accepts the repository token with an email" do
    body = { jsonrpc: "2.0", id: 1, method: "tools/list" }
    post "/mcp", params: body, headers: headers.merge("Accept" => "application/json, text/event-stream"), as: :json
    assert_response :success
    assert_equal 3, response.parsed_body.dig("result", "tools").size

    post "/mcp", params: body, headers: headers(nil), as: :json
    assert_response :unprocessable_entity
  end

  test "an admin creates, replaces and revokes the token from the repositories page" do
    post session_path, params: { email_address: create_person("Boss", role: "admin").email_address, password: "password123" }

    post token_admin_repository_path(@mobile)
    assert_response :success
    shown = response.body[/asr_[A-Za-z0-9]+/]
    assert_equal @mobile, Repository.authenticate(shown)
    assert_match "AGENT_STANDUP_REPO_TOKEN", response.body
    assert_match "init-repo", response.body

    get admin_repositories_path
    assert_select "span", text: "Token active", count: 2
    assert_no_match(/asr_/, response.body)

    delete token_admin_repository_path(@mobile)
    assert_redirected_to admin_repositories_path
    assert_nil Repository.authenticate(shown)
  end
end
