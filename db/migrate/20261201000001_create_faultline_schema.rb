class CreateFaultlineSchema < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :email_address, null: false
      t.string :name, null: false
      t.string :password_digest, null: false
      t.timestamps
    end
    add_index :users, :email_address, unique: true

    create_table :sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.string :ip_address
      t.string :user_agent
      t.timestamps
    end

    create_table :workspaces do |t|
      t.string :name, null: false
      t.string :slug, null: false
      t.boolean :demo, null: false, default: false
      t.references :owner, null: false, foreign_key: { to_table: :users }
      t.timestamps
    end
    add_index :workspaces, :slug, unique: true
    add_index :workspaces, :demo

    create_table :workspace_memberships do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :role, null: false, default: "member"
      t.timestamps
    end
    add_index :workspace_memberships, [ :workspace_id, :user_id ], unique: true

    create_table :repository_sources do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :name, null: false
      t.string :source_type, null: false
      t.string :repo_url
      t.string :default_branch, null: false, default: "main"
      t.text :access_token
      t.string :sync_status, null: false, default: "pending"
      t.datetime :last_synced_at
      t.text :sync_error
      t.timestamps
    end

    create_table :mcp_server_configs do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :name, null: false
      t.string :endpoint_url, null: false
      t.string :auth_header_name, null: false, default: "Authorization"
      t.text :auth_token
      t.jsonb :allowed_tools, null: false, default: []
      t.boolean :enabled, null: false, default: true
      t.timestamps
    end

    create_table :mcp_api_tokens do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :name, null: false
      t.string :token_prefix, null: false
      t.string :token_digest, null: false
      t.jsonb :scopes, null: false, default: [ "mcp:read" ]
      t.datetime :last_used_at
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :mcp_api_tokens, :token_digest, unique: true

    create_table :incidents do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :repository_source, null: true, foreign_key: true
      t.references :created_by, null: true, foreign_key: { to_table: :users }
      t.string :title, null: false
      t.string :severity, null: false, default: "sev2"
      t.string :status, null: false, default: "open"
      t.text :raw_input, null: false
      t.jsonb :metadata, null: false, default: {}
      t.tsvector :search_vector
      t.timestamps
    end
    add_index :incidents, :search_vector, using: :gin
    add_index :incidents, [ :workspace_id, :status ]

    create_table :investigation_runs do |t|
      t.references :incident, null: false, foreign_key: true
      t.string :status, null: false, default: "queued"
      t.string :mode, null: false, default: "live"
      t.string :provider
      t.string :model
      t.integer :max_steps, null: false, default: 10
      t.integer :step_count, null: false, default: 0
      t.integer :prompt_tokens, null: false, default: 0
      t.integer :completion_tokens, null: false, default: 0
      t.integer :estimated_cost_cents, null: false, default: 0
      t.integer :duration_ms, null: false, default: 0
      t.jsonb :draft_payload, null: false, default: {}
      t.jsonb :verification_summary, null: false, default: {}
      t.text :error_message
      t.datetime :started_at
      t.datetime :completed_at
      t.timestamps
    end
    add_index :investigation_runs, [ :incident_id, :created_at ]

    create_table :tool_calls do |t|
      t.references :investigation_run, null: false, foreign_key: true
      t.integer :step_number, null: false
      t.string :mcp_server_name, null: false
      t.string :tool_name, null: false
      t.jsonb :arguments, null: false, default: {}
      t.jsonb :result_payload, null: false, default: {}
      t.text :result_excerpt
      t.string :status, null: false, default: "ok"
      t.integer :duration_ms, null: false, default: 0
      t.timestamps
    end
    add_index :tool_calls, [ :investigation_run_id, :step_number ]

    create_table :citations do |t|
      t.references :investigation_run, null: false, foreign_key: true
      t.references :tool_call, null: true, foreign_key: true
      t.string :claim_type, null: false
      t.integer :claim_index, null: false, default: 0
      t.string :source_type, null: false
      t.string :locator, null: false
      t.text :quoted_text, null: false
      t.string :verification_status, null: false, default: "unverified"
      t.text :verification_note
      t.timestamps
    end
    add_index :citations, [ :investigation_run_id, :claim_type, :claim_index ], name: "index_citations_on_run_and_claim"

    create_table :runbooks do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :source_incident, null: true, foreign_key: { to_table: :incidents }
      t.string :title, null: false
      t.string :slug, null: false
      t.string :status, null: false, default: "draft"
      t.jsonb :tags, null: false, default: []
      t.bigint :current_revision_id
      t.references :approved_by, null: true, foreign_key: { to_table: :users }
      t.datetime :approved_at
      t.tsvector :search_vector
      t.timestamps
    end
    add_index :runbooks, [ :workspace_id, :slug ], unique: true
    add_index :runbooks, :search_vector, using: :gin
    add_index :runbooks, [ :workspace_id, :status ]

    create_table :runbook_revisions do |t|
      t.references :runbook, null: false, foreign_key: true
      t.references :investigation_run, null: true, foreign_key: true
      t.integer :version_number, null: false
      t.text :summary
      t.jsonb :timeline, null: false, default: []
      t.jsonb :root_cause_hypotheses, null: false, default: []
      t.jsonb :steps, null: false, default: []
      t.jsonb :verification_checks, null: false, default: []
      t.text :markdown_body
      t.references :created_by, null: true, foreign_key: { to_table: :users }
      t.references :approved_by, null: true, foreign_key: { to_table: :users }
      t.datetime :approved_at
      t.timestamps
    end
    add_index :runbook_revisions, [ :runbook_id, :version_number ], unique: true

    add_foreign_key :runbooks, :runbook_revisions, column: :current_revision_id

    create_table :audit_events do |t|
      t.references :workspace, null: false, foreign_key: true
      t.string :actor_type, null: false
      t.string :actor_id
      t.string :action, null: false
      t.string :resource_type
      t.string :resource_id
      t.jsonb :metadata, null: false, default: {}
      t.string :previous_hash, null: false
      t.string :entry_hash, null: false
      t.datetime :created_at, null: false
    end
    add_index :audit_events, [ :workspace_id, :created_at ]
    add_index :audit_events, :entry_hash, unique: true
  end
end
