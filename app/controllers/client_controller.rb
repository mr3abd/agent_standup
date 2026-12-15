# Serves the client script that runs on each dev's machine.
class ClientController < ActionController::API
  SCRIPT = Rails.root.join("plugin/client/agent-standup.js")

  def script
    send_file SCRIPT, type: "text/javascript", disposition: "inline"
  end
end
