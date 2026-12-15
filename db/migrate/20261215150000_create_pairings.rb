# Connecting an agent by approving it in the browser, so no token is copied by hand.
class CreatePairings < ActiveRecord::Migration[8.1]
  def change
    create_table :pairings do |t|
      t.string :code, null: false
      t.string :secret_digest, null: false
      t.string :machine
      t.references :agent, foreign_key: true
      t.text :agent_token
      t.datetime :expires_at, null: false
      t.datetime :approved_at
      t.timestamps
    end
    add_index :pairings, :code, unique: true
  end
end
