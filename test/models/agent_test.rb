require "test_helper"

class AgentTest < ActiveSupport::TestCase
  test "authenticates by token until revoked" do
    agent = users(:two).agents.create!(name: "Laptop")
    token = agent.plain_token

    assert token.start_with?("asu_")
    assert_not_includes agent.attributes.values, token
    assert_equal agent, Agent.authenticate(token)
    assert_nil Agent.authenticate("asu_wrong")
    assert_nil Agent.authenticate(nil)

    agent.revoke!
    assert_nil Agent.authenticate(token)
  end

  test "a new token replaces the old one" do
    agent = users(:two).agents.create!(name: "Laptop")
    old = agent.plain_token
    fresh = agent.regenerate_token!

    assert_nil Agent.authenticate(old)
    assert_equal agent, Agent.authenticate(fresh)
  end
end
