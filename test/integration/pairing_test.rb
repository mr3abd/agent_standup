require "test_helper"

# Connecting an agent by approving a code in the browser instead of copying a token.
class PairingTest < ActionDispatch::IntegrationTest
  setup do
    complete_setup!
    @omar = create_person("Omar", squad: "Teachers")
    post "/api/v1/pairings", params: { machine: "omars-macbook" }, as: :json
    @code, @secret = response.parsed_body.values_at("code", "secret")
  end

  def claim(code: @code, secret: @secret)
    post "/api/v1/pairings/claim", params: { code: code, secret: secret }, as: :json
  end

  def sign_in(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end

  test "the client gets a code and a link, and nothing until someone approves" do
    assert_response :created
    assert_match(/\A[A-Z2-9]{4}-[A-Z2-9]{4}\z/, @code)
    assert_equal pairing_url(@code), response.parsed_body["approve_url"]

    claim
    assert_response :accepted
    assert_equal 0, Agent.count
  end

  test "approving in the browser creates the agent and hands its token to the client once" do
    get pairing_path(@code)
    assert_redirected_to new_session_path, "approval needs a signed-in person"

    sign_in @omar
    get pairing_path(@code.downcase.delete("-"))
    assert_response :success
    assert_select "input[name=name][value=?]", "Omar · Claude Code · omars-macbook"
    assert_no_match(/asu_/, response.body)

    patch pairing_path(@code), params: { name: "Omar · laptop" }
    agent = @omar.agents.sole
    assert_redirected_to agent_path(agent)
    assert_equal "Omar · laptop", agent.name

    claim(secret: "wrong")
    assert_response :forbidden
    claim
    assert_response :success
    token = response.parsed_body["token"]
    assert_equal agent, Agent.authenticate(token)

    claim
    assert_response :gone, "the token cannot be collected twice"
    assert_equal 0, Pairing.count
  end

  test "codes expire and unknown codes are refused" do
    travel Pairing::LIFETIME + 1.minute do
      claim
      assert_response :gone

      sign_in @omar
      patch pairing_path(@code), params: { name: "late" }
      assert_redirected_to new_pairing_path
      assert_equal 0, Agent.count
    end

    claim(code: "ZZZZ-ZZZZ")
    assert_response :gone
  end

  test "the token is not readable in the database while it waits to be collected" do
    sign_in @omar
    patch pairing_path(@code), params: { name: "Omar · laptop" }

    stored = Pairing.connection.select_value("SELECT agent_token FROM pairings")
    assert_no_match(/asu_/, stored)
  end
end
