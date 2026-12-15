class AddSso < ActiveRecord::Migration[8.1]
  def change
    change_table :settings do |t|
      t.boolean :sso_enabled, null: false, default: false
      t.string :sso_label
      t.string :sso_issuer
      t.string :sso_client_id
      t.text :sso_client_secret
      t.string :sso_domains
      t.boolean :sso_only, null: false, default: false
      t.boolean :sso_trust_unverified_email, null: false, default: false
    end

    add_column :users, :sso_subject, :string
    add_index :users, :sso_subject, unique: true
  end
end
