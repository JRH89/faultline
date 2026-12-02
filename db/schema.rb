# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_02_070000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "audit_events", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "actor_type", null: false
    t.string "actor_id"
    t.string "action", null: false
    t.string "resource_type"
    t.string "resource_id"
    t.jsonb "metadata", default: {}, null: false
    t.string "previous_hash", null: false
    t.string "entry_hash", null: false
    t.datetime "created_at", null: false
    t.index ["entry_hash"], name: "index_audit_events_on_entry_hash", unique: true
    t.index ["workspace_id", "created_at"], name: "index_audit_events_on_workspace_id_and_created_at"
    t.index ["workspace_id"], name: "index_audit_events_on_workspace_id"
  end

  create_table "citations", force: :cascade do |t|
    t.bigint "investigation_run_id", null: false
    t.bigint "tool_call_id"
    t.string "claim_type", null: false
    t.integer "claim_index", default: 0, null: false
    t.string "source_type", null: false
    t.string "locator", null: false
    t.text "quoted_text", null: false
    t.string "verification_status", default: "unverified", null: false
    t.text "verification_note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["investigation_run_id", "claim_type", "claim_index"], name: "index_citations_on_run_and_claim"
    t.index ["investigation_run_id"], name: "index_citations_on_investigation_run_id"
    t.index ["tool_call_id"], name: "index_citations_on_tool_call_id"
  end

  create_table "incident_comments", force: :cascade do |t|
    t.bigint "incident_id", null: false
    t.bigint "user_id", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["incident_id", "created_at"], name: "index_incident_comments_on_incident_id_and_created_at"
    t.index ["incident_id"], name: "index_incident_comments_on_incident_id"
    t.index ["user_id"], name: "index_incident_comments_on_user_id"
  end

  create_table "incidents", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "repository_source_id"
    t.bigint "created_by_id"
    t.string "title", null: false
    t.string "severity", default: "sev2", null: false
    t.string "status", default: "open", null: false
    t.text "raw_input", null: false
    t.jsonb "metadata", default: {}, null: false
    t.tsvector "search_vector"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_incidents_on_created_by_id"
    t.index ["repository_source_id"], name: "index_incidents_on_repository_source_id"
    t.index ["search_vector"], name: "index_incidents_on_search_vector", using: :gin
    t.index ["workspace_id", "status"], name: "index_incidents_on_workspace_id_and_status"
    t.index ["workspace_id"], name: "index_incidents_on_workspace_id"
  end

  create_table "investigation_runs", force: :cascade do |t|
    t.bigint "incident_id", null: false
    t.string "status", default: "queued", null: false
    t.string "mode", default: "live", null: false
    t.string "provider"
    t.string "model"
    t.integer "max_steps", default: 10, null: false
    t.integer "step_count", default: 0, null: false
    t.integer "prompt_tokens", default: 0, null: false
    t.integer "completion_tokens", default: 0, null: false
    t.integer "estimated_cost_cents", default: 0, null: false
    t.integer "duration_ms", default: 0, null: false
    t.jsonb "draft_payload", default: {}, null: false
    t.jsonb "verification_summary", default: {}, null: false
    t.text "error_message"
    t.datetime "started_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["incident_id", "created_at"], name: "index_investigation_runs_on_incident_id_and_created_at"
    t.index ["incident_id"], name: "index_investigation_runs_on_incident_id"
  end

  create_table "mcp_api_tokens", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "name", null: false
    t.string "token_prefix", null: false
    t.string "token_digest", null: false
    t.jsonb "scopes", default: ["mcp:read"], null: false
    t.datetime "last_used_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_mcp_api_tokens_on_token_digest", unique: true
    t.index ["workspace_id"], name: "index_mcp_api_tokens_on_workspace_id"
  end

  create_table "mcp_server_configs", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "name", null: false
    t.string "endpoint_url", null: false
    t.string "auth_header_name", default: "Authorization", null: false
    t.text "auth_token"
    t.jsonb "allowed_tools", default: [], null: false
    t.boolean "enabled", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id"], name: "index_mcp_server_configs_on_workspace_id"
  end

  create_table "notification_webhooks", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "name", null: false
    t.string "webhook_type", default: "slack", null: false
    t.string "endpoint_url", null: false
    t.text "signing_secret"
    t.jsonb "events", default: ["investigation.completed", "runbook.approved"], null: false
    t.boolean "enabled", default: true, null: false
    t.datetime "last_delivered_at"
    t.text "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id"], name: "index_notification_webhooks_on_workspace_id"
  end

  create_table "repository_sources", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "name", null: false
    t.string "source_type", null: false
    t.string "repo_url"
    t.string "default_branch", default: "main", null: false
    t.text "access_token"
    t.string "sync_status", default: "pending", null: false
    t.datetime "last_synced_at"
    t.text "sync_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "webhook_secret"
    t.index ["workspace_id"], name: "index_repository_sources_on_workspace_id"
  end

  create_table "runbook_revisions", force: :cascade do |t|
    t.bigint "runbook_id", null: false
    t.bigint "investigation_run_id"
    t.integer "version_number", null: false
    t.text "summary"
    t.jsonb "timeline", default: [], null: false
    t.jsonb "root_cause_hypotheses", default: [], null: false
    t.jsonb "steps", default: [], null: false
    t.jsonb "verification_checks", default: [], null: false
    t.text "markdown_body"
    t.bigint "created_by_id"
    t.bigint "approved_by_id"
    t.datetime "approved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["approved_by_id"], name: "index_runbook_revisions_on_approved_by_id"
    t.index ["created_by_id"], name: "index_runbook_revisions_on_created_by_id"
    t.index ["investigation_run_id"], name: "index_runbook_revisions_on_investigation_run_id"
    t.index ["runbook_id", "version_number"], name: "index_runbook_revisions_on_runbook_id_and_version_number", unique: true
    t.index ["runbook_id"], name: "index_runbook_revisions_on_runbook_id"
  end

  create_table "runbooks", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "source_incident_id"
    t.string "title", null: false
    t.string "slug", null: false
    t.string "status", default: "draft", null: false
    t.jsonb "tags", default: [], null: false
    t.bigint "current_revision_id"
    t.bigint "approved_by_id"
    t.datetime "approved_at"
    t.tsvector "search_vector"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "public_share_token"
    t.index ["approved_by_id"], name: "index_runbooks_on_approved_by_id"
    t.index ["public_share_token"], name: "index_runbooks_on_public_share_token", unique: true
    t.index ["search_vector"], name: "index_runbooks_on_search_vector", using: :gin
    t.index ["source_incident_id"], name: "index_runbooks_on_source_incident_id"
    t.index ["workspace_id", "slug"], name: "index_runbooks_on_workspace_id_and_slug", unique: true
    t.index ["workspace_id", "status"], name: "index_runbooks_on_workspace_id_and_status"
    t.index ["workspace_id"], name: "index_runbooks_on_workspace_id"
  end

  create_table "sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "tool_calls", force: :cascade do |t|
    t.bigint "investigation_run_id", null: false
    t.integer "step_number", null: false
    t.string "mcp_server_name", null: false
    t.string "tool_name", null: false
    t.jsonb "arguments", default: {}, null: false
    t.jsonb "result_payload", default: {}, null: false
    t.text "result_excerpt"
    t.string "status", default: "ok", null: false
    t.integer "duration_ms", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["investigation_run_id", "step_number"], name: "index_tool_calls_on_investigation_run_id_and_step_number"
    t.index ["investigation_run_id"], name: "index_tool_calls_on_investigation_run_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email_address", null: false
    t.string "name", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
  end

  create_table "workspace_invitations", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "invited_by_id", null: false
    t.string "email_address", null: false
    t.string "role", default: "member", null: false
    t.string "token", null: false
    t.datetime "expires_at", null: false
    t.datetime "accepted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["invited_by_id"], name: "index_workspace_invitations_on_invited_by_id"
    t.index ["token"], name: "index_workspace_invitations_on_token", unique: true
    t.index ["workspace_id", "email_address"], name: "index_workspace_invitations_on_workspace_id_and_email_address"
    t.index ["workspace_id"], name: "index_workspace_invitations_on_workspace_id"
  end

  create_table "workspace_memberships", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "user_id", null: false
    t.string "role", default: "member", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_workspace_memberships_on_user_id"
    t.index ["workspace_id", "user_id"], name: "index_workspace_memberships_on_workspace_id_and_user_id", unique: true
    t.index ["workspace_id"], name: "index_workspace_memberships_on_workspace_id"
  end

  create_table "workspaces", force: :cascade do |t|
    t.string "name", null: false
    t.string "slug", null: false
    t.boolean "demo", default: false, null: false
    t.bigint "owner_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "monthly_budget_cents"
    t.integer "retention_days", default: 90, null: false
    t.string "plan", default: "free", null: false
    t.string "stripe_customer_id"
    t.string "stripe_subscription_id"
    t.index ["demo"], name: "index_workspaces_on_demo"
    t.index ["owner_id"], name: "index_workspaces_on_owner_id"
    t.index ["slug"], name: "index_workspaces_on_slug", unique: true
    t.index ["stripe_customer_id"], name: "index_workspaces_on_stripe_customer_id"
    t.index ["stripe_subscription_id"], name: "index_workspaces_on_stripe_subscription_id"
  end

  add_foreign_key "audit_events", "workspaces"
  add_foreign_key "citations", "investigation_runs"
  add_foreign_key "citations", "tool_calls"
  add_foreign_key "incident_comments", "incidents"
  add_foreign_key "incident_comments", "users"
  add_foreign_key "incidents", "repository_sources"
  add_foreign_key "incidents", "users", column: "created_by_id"
  add_foreign_key "incidents", "workspaces"
  add_foreign_key "investigation_runs", "incidents"
  add_foreign_key "mcp_api_tokens", "workspaces"
  add_foreign_key "mcp_server_configs", "workspaces"
  add_foreign_key "notification_webhooks", "workspaces"
  add_foreign_key "repository_sources", "workspaces"
  add_foreign_key "runbook_revisions", "investigation_runs"
  add_foreign_key "runbook_revisions", "runbooks"
  add_foreign_key "runbook_revisions", "users", column: "approved_by_id"
  add_foreign_key "runbook_revisions", "users", column: "created_by_id"
  add_foreign_key "runbooks", "incidents", column: "source_incident_id"
  add_foreign_key "runbooks", "runbook_revisions", column: "current_revision_id"
  add_foreign_key "runbooks", "users", column: "approved_by_id"
  add_foreign_key "runbooks", "workspaces"
  add_foreign_key "sessions", "users"
  add_foreign_key "tool_calls", "investigation_runs"
  add_foreign_key "workspace_invitations", "users", column: "invited_by_id"
  add_foreign_key "workspace_invitations", "workspaces"
  add_foreign_key "workspace_memberships", "users"
  add_foreign_key "workspace_memberships", "workspaces"
  add_foreign_key "workspaces", "users", column: "owner_id"
end
