# Pull requests as a second source of stand-up entries, sent by CI and summarised on the server.
class AddPullRequestSource < ActiveRecord::Migration[8.1]
  def change
    # Where a repository's entries come from: "agents", "pull_requests" or "both".
    add_column :repositories, :source, :string, null: false, default: "agents"
    # Other emails and usernames a person commits with, to match pull request authors.
    add_column :users, :git_identities, :text
  end
end
