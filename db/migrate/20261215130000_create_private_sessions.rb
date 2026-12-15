# Sessions a developer marked private. Their entries are removed and later pushes are refused,
# so a session with something sensitive in it cannot come back through a retry or another sync.
class CreatePrivateSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :private_sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.string :session_id, null: false
      t.timestamps
    end
    add_index :private_sessions, %i[user_id session_id], unique: true
  end
end
