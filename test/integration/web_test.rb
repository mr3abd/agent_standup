require "test_helper"

class WebTest < ActionDispatch::IntegrationTest
  def sign_in(user, password = "password123")
    post session_path, params: { email_address: user.email_address, password: password }
  end

  test "a fresh install walks through the wizard without any configuration" do
    User.delete_all

    get root_path
    assert_redirected_to setup_path
    get new_session_path
    assert_redirected_to setup_path

    patch setup_path, params: { user: { name: "Abdo", email_address: "abdo@example.com", password: "short" } }
    assert_response :unprocessable_entity

    patch setup_path, params: { user: { name: "Abdo", email_address: "abdo@example.com", password: "long-enough-1" } }
    assert_redirected_to setup_path(step: "company")
    assert User.sole.admin?

    get root_path
    assert_redirected_to setup_path, "an admin is kept in the wizard until setup is finished"

    patch setup_path(step: "company"), params: { setting: { company_name: "Acme", timezone: "Cairo", standup_time: "00:45", same_squad_days: 7, cross_squad_days: 20 } }
    assert_redirected_to setup_path(step: "llm")

    patch setup_path(step: "llm"), params: { setting: { llm_provider: "anthropic", llm_api_key: "sk-test", embedding_provider: "" } }
    assert_redirected_to setup_path(step: "team")

    patch setup_path(step: "team"), params: { squad_name: "Payments", repository_remote: "git@github.com:acme/app.git" }
    assert_redirected_to setup_path(step: "agent")

    patch setup_path(step: "agent"), params: { agent_name: "Abdo · Claude Code" }
    assert_response :success
    assert_match %r{agent-standup\.js connect --url http://www\.example\.com --token asu_\w+}, response.body

    patch setup_path(step: "agent"), params: { finish: 1 }
    assert_redirected_to root_path

    setting = Setting.current
    assert setting.setup_complete?
    assert_equal [ "Acme", "Cairo", "00:45", 7, 20, "anthropic", "sk-test" ],
      [ setting.company_name, setting.timezone, setting.standup_time, setting.same_squad_days, setting.cross_squad_days, setting.llm_provider, setting.llm_api_key ]
    assert_not_equal "sk-test", Setting.connection.select_value("SELECT llm_api_key FROM settings"), "the API key is encrypted at rest"
    assert_equal [ "Payments", "github.com/acme/app", 1 ], [ User.sole.squad.name, Repository.sole.remote_url, Agent.count ]

    get root_path
    assert_response :success
    assert_includes response.body, "No stand-up has run yet"
  end

  test "the wizard cannot be used to create a second admin" do
    complete_setup!
    patch setup_path, params: { user: { name: "Eve", email_address: "eve@example.com", password: "long-enough-1" } }

    assert_redirected_to new_session_path
    assert_nil User.find_by(email_address: "eve@example.com")
  end

  test "members cannot open admin pages" do
    complete_setup!
    member = create_person("Mona")
    sign_in member

    [ admin_squads_path, admin_users_path, admin_agents_path, admin_repositories_path, admin_settings_path ].each do |path|
      get path
      assert_redirected_to root_path, path
    end
    post admin_squads_path, params: { squad: { name: "Sneaky" } }
    assert_nil Squad.find_by(name: "Sneaky")
  end

  test "an admin sets up a squad, a repository and a person, who then joins and connects an agent" do
    complete_setup!
    admin = create_person("Boss", role: "admin")
    sign_in admin

    post admin_squads_path, params: { squad: { name: "Payments" } }
    squad = Squad.find_by!(name: "Payments")
    post admin_squads_path, params: { squad: { name: "payments" } }
    assert_response :unprocessable_entity

    post admin_repositories_path, params: { repository: { remote_url: "https://github.com/acme/app.git" } }
    assert_equal "github.com/acme/app", Repository.sole.remote_url

    post admin_users_path, params: { user: { name: "Omar", email_address: "omar@example.com", role: "member", squad_id: squad.id } }
    omar = User.find_by!(email_address: "omar@example.com")
    get admin_users_path
    token = response.body[%r{/invitations/([^"<\s]+)}, 1]
    assert token, "the people page shows the invite link"
    delete session_path

    get invitation_path(token)
    assert_response :success
    patch invitation_path(token), params: { user: { name: "Omar H", password: "omars-password" } }
    assert_redirected_to new_agent_path
    assert_not omar.reload.invited?

    get invitation_path(token)
    assert_redirected_to new_session_path, "an invite link works once"

    post agents_path, params: { agent: { name: "Omar · MacBook", kind: "claude_code" } }
    assert_response :success
    plain = response.body[/--token (asu_\w+)/, 1]
    agent = omar.agents.sole
    assert_equal agent, Agent.authenticate(plain)

    get status_agent_path(agent)
    assert_includes response.body, "Waiting for the first sync"

    delete agent_path(agent)
    assert_nil Agent.authenticate(plain)
  end

  test "an alert can be snoozed and unsnoozed" do
    complete_setup!
    admin = create_person("Boss", role: "admin")
    ahmed, omar = create_person("Ahmed", squad: "Students"), create_person("Omar", squad: "Teachers")
    create_compact(ahmed, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    create_compact(omar, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    Standups::Runner.new(date: TODAY, client: FakeLlm.new, notify: false).call
    alert = Alert.sole
    sign_in admin

    get alert_path(alert)
    assert_select "form[action='#{snooze_alert_path(alert)}'] button", text: "1 week"
    assert_select "a.nav-link span.badge", text: "1"

    post snooze_alert_path(alert), params: { days: 5 }
    assert_not alert.reload.snoozed?, "only the offered lengths are accepted"

    post snooze_alert_path(alert), params: { days: 7 }
    assert_redirected_to alert_path(alert)
    assert alert.reload.snoozed?

    get alert_path(alert)
    assert_includes response.body, "Snoozed until"
    assert_select "button", text: "Unsnooze"
    assert_select "a.nav-link span.badge", count: 0

    get alerts_path
    assert_includes response.body, "No active alerts"
    get alerts_path(status: "snoozed")
    assert_includes response.body, alert.title
    assert_includes response.body, "Snoozed until"

    delete snooze_alert_path(alert)
    assert_not alert.reload.snoozed?
    get alerts_path
    assert_includes response.body, alert.title

    alert.update!(status: "resolved")
    post snooze_alert_path(alert), params: { days: 1 }
    assert_nil alert.reload.snoozed_until
    get alert_path(alert)
    assert_select "button", text: "1 week", count: 0
  end

  test "alerts can be filtered and handled" do
    complete_setup!
    admin = create_person("Boss", role: "admin")
    ahmed, omar = create_person("Ahmed", squad: "Students"), create_person("Omar", squad: "Teachers")
    create_compact(ahmed, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    create_compact(omar, artifacts: %w[BulkUpload::Importer], topics: %w[bulk-upload csv-import])
    Standups::Runner.new(date: TODAY, client: FakeLlm.new, notify: false).call
    alert = Alert.sole
    sign_in admin

    get alerts_path
    assert_includes response.body, alert.title
    get alerts_path(kind: "conflict")
    assert_includes response.body, "No alerts match these filters"
    get alerts_path(squad_id: Squad.find_by!(name: "Teachers").id, scope: "cross_squad", kind: "duplicate")
    assert_includes response.body, alert.title

    get alert_path(alert)
    assert_response :success
    assert_includes response.body, "BulkUpload::Importer"

    patch alert_path(alert), params: { alert: { status: "resolved", note: "Omar will use Ahmed's importer", owner_id: omar.id } }
    assert_equal [ "resolved", omar ], [ alert.reload.status, alert.owner ]
    get alerts_path
    assert_includes response.body, "No active alerts"

    get standup_path(TODAY)
    assert_response :success
    get compacts_path(q: "BulkUpload")
    assert_response :success
  end

  test "settings keep the stored API key when the field is left empty, and can start a stand-up" do
    complete_setup!(llm_provider: "openai", llm_api_key: "sk-keep")
    sign_in create_person("Boss", role: "admin")

    patch admin_settings_path, params: { setting: { company_name: "Acme", timezone: "UTC", standup_time: "23:30", same_squad_days: 10, cross_squad_days: 15, llm_provider: "openai", llm_api_key: "", webhook_url: "ftp://nope" } }
    assert_response :unprocessable_entity

    patch admin_settings_path, params: { setting: { company_name: "Acme", timezone: "UTC", standup_time: "23:30", same_squad_days: 10, cross_squad_days: 15, llm_provider: "openai", llm_api_key: "", webhook_url: "https://example.com/hook" } }
    assert_redirected_to admin_settings_path
    assert_equal [ "sk-keep", "23:30", "https://example.com/hook" ], Setting.current.then { |s| [ s.llm_api_key, s.standup_time, s.webhook_url ] }

    assert_enqueued_with(job: RunStandupJob) { post run_standup_admin_settings_path }
  end
  test "the owner or an admin can remove an entry, which makes its session private" do
    complete_setup!
    omar, sara = create_person("Omar", squad: "Teachers"), create_person("Sara", squad: "Payments")
    entry = create_compact(omar, product: "Pasted something sensitive")
    agent = omar.agents.create!(name: "Omar · Claude Code")

    sign_in sara
    get compact_path(entry)
    assert_select "form[action=?]", compact_path(entry), count: 0
    delete compact_path(entry)
    assert_redirected_to compact_path(entry)
    assert Compact.exists?(entry.id), "someone else cannot remove it"

    sign_in omar
    get compact_path(entry)
    assert_select "form[action=?] button", compact_path(entry), text: "Remove and make private"
    delete compact_path(entry)
    assert_redirected_to compacts_path
    assert_not Compact.exists?(entry.id)

    post "/api/v1/compacts", params: { session_id: entry.session_id, work_date: entry.work_date.iso8601, repository_remote: entry.repository.remote_url,
                                        product_summary: "again" }, headers: { "Authorization" => "Bearer #{agent.plain_token}" }, as: :json
    assert_equal "session_private", response.parsed_body["error"], "the next sync from the machine is refused"
  end
end
