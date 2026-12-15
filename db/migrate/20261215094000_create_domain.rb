class CreateDomain < ActiveRecord::Migration[8.1]
  def change
    enable_extension "vector"
    enable_extension "pg_trgm"

    create_table :settings do |t|
      t.string :company_name
      t.string :timezone, null: false, default: "UTC"
      t.string :standup_time, null: false, default: "00:30"
      t.integer :same_squad_days, null: false, default: 10
      t.integer :cross_squad_days, null: false, default: 15
      t.string :llm_provider
      t.string :llm_model
      t.text :llm_api_key
      t.string :llm_url
      t.string :embedding_provider
      t.string :embedding_model
      t.text :embedding_api_key
      t.string :embedding_url
      t.string :webhook_url
      t.datetime :setup_completed_at
      t.timestamps
    end

    create_table :squads do |t|
      t.string :name, null: false
      t.timestamps
    end
    add_index :squads, "lower(name)", unique: true

    change_table :users do |t|
      t.string :name, null: false, default: ""
      t.string :role, null: false, default: "member"
      t.references :squad, foreign_key: { on_delete: :nullify }
      t.datetime :invitation_accepted_at
    end

    create_table :agents do |t|
      t.references :user, null: false, foreign_key: true
      t.string :name, null: false
      t.string :kind, null: false, default: "claude_code"
      t.string :token_digest, null: false
      t.datetime :last_synced_at
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :agents, :token_digest, unique: true

    create_table :repositories do |t|
      t.string :name, null: false
      t.string :remote_url, null: false
      t.timestamps
    end
    add_index :repositories, :remote_url, unique: true

    create_table :compacts do |t|
      t.references :user, null: false, foreign_key: true
      t.references :agent, foreign_key: { on_delete: :nullify }
      t.references :squad, foreign_key: { on_delete: :nullify }
      t.references :repository, foreign_key: { on_delete: :nullify }
      t.date :work_date, null: false
      t.string :session_id, null: false
      t.string :branch
      t.string :kind, null: false, default: "worked"
      t.string :status, null: false, default: "in_progress"
      t.text :product_summary, null: false, default: ""
      t.text :tech_summary, null: false, default: ""
      t.string :pr_url
      t.vector :embedding
      t.string :embedding_model
      t.timestamps
    end
    add_index :compacts, [ :session_id, :work_date ], unique: true
    add_index :compacts, :work_date
    add_index :compacts, "(product_summary || ' ' || tech_summary) gin_trgm_ops", using: :gin, name: "index_compacts_on_summaries_trgm"

    create_table :compact_signals do |t|
      t.references :compact, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.string :value, null: false
    end
    add_index :compact_signals, [ :kind, :value ]
    add_index :compact_signals, [ :compact_id, :kind, :value ], unique: true

    create_table :standups do |t|
      t.date :date, null: false
      t.string :status, null: false, default: "running"
      t.datetime :started_at
      t.datetime :finished_at
      t.jsonb :stats, null: false, default: {}
      t.text :digest
      t.text :error
      t.timestamps
    end
    add_index :standups, :date, unique: true

    create_table :alerts do |t|
      t.references :standup, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.string :severity, null: false, default: "medium"
      t.string :scope, null: false
      t.string :status, null: false, default: "open"
      t.string :title, null: false
      t.text :explanation
      t.text :recommendation
      t.references :owner, foreign_key: { to_table: :users, on_delete: :nullify }
      t.text :note
      t.string :fingerprint, null: false
      t.string :judged_by, null: false, default: "heuristic"
      t.datetime :last_seen_at
      t.timestamps
    end
    add_index :alerts, :fingerprint, unique: true
    add_index :alerts, [ :status, :severity ]

    create_table :alert_compacts do |t|
      t.references :alert, null: false, foreign_key: { on_delete: :cascade }
      t.references :compact, null: false, foreign_key: { on_delete: :cascade }
    end
    add_index :alert_compacts, [ :alert_id, :compact_id ], unique: true
  end
end
