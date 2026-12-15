# MCP endpoint (Streamable HTTP, stateless JSON responses). Each request builds a server
# bound to the calling agent, so tools know who is asking.
class McpController < ActionController::API
  TOOLS = [ CheckOverlapTool, SearchWorkTool, AnnounceWorkTool ].freeze

  def handle
    return head(:method_not_allowed, allow: "POST") unless request.post?

    agent = Agent.authenticate(request.authorization.to_s[/\ABearer (.+)\z/, 1])
    return render(json: { error: "unauthorized" }, status: :unauthorized) unless agent

    server = MCP::Server.new(
      name: "agent-standup", version: "1.0.0",
      instructions: "Daily stand-up between coding agents. Call check_overlap before starting a feature or refactor " \
                    "to see whether a teammate or another squad already built or is building the same thing.",
      tools: TOOLS, server_context: { agent: agent, user: agent.user }
    )
    response = server.handle_json(request.raw_post)
    response ? render(json: response) : head(:accepted)
  end
end
