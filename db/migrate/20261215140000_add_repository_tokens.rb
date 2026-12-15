# Repo mode: one token per repository, for sessions that run where a personal agent token cannot
# be installed (cloud sessions). The developer is identified by their git email.
class AddRepositoryTokens < ActiveRecord::Migration[8.1]
  def change
    add_column :repositories, :token_digest, :string
    add_column :repositories, :token_created_at, :datetime
    add_index :repositories, :token_digest, unique: true
    add_reference :agents, :repository, foreign_key: true
  end
end
