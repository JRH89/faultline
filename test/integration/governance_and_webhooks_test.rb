require "test_helper"
require "openssl"

class GovernanceAndWebhooksTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  test "GitHub push webhook validates HMAC signature and enqueues sync job" do
    user = User.create!(name: "GH Owner", email_address: "gh-#{SecureRandom.hex(4)}@test.dev", password: "password123")
    ws = Workspace.create!(name: "GH WS", owner: user)
    source = ws.repository_sources.create!(
      name: "api-service",
      source_type: "github_public",
      repo_url: "https://github.com/jrh89/faultline.git",
      default_branch: "main",
      webhook_secret: "super_secret_gh_key"
    )

    body = { ref: "refs/heads/main" }.to_json

    # Rejects missing/bad signature
    post api_v1_github_webhook_path(source),
      params: body,
      headers: { "CONTENT_TYPE" => "application/json", "X-GitHub-Event" => "push", "X-Hub-Signature-256" => "sha256=bad" }
    assert_response :unauthorized

    # Accepts valid HMAC-SHA256 signature and queues Repositories::SyncJob
    sig = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', 'super_secret_gh_key', body)}"
    assert_enqueued_with(job: Repositories::SyncJob, args: [ source.id ]) do
      post api_v1_github_webhook_path(source),
        params: body,
        headers: { "CONTENT_TYPE" => "application/json", "X-GitHub-Event" => "push", "X-Hub-Signature-256" => sig }
    end
    assert_response :accepted
    assert ws.audit_events.where(action: "repository_source.webhook_sync_queued").exists?
  end

  test "workspace monthly budget cap halts live investigation and writes audit event" do
    user = User.create!(name: "Budget Owner", email_address: "budget-#{SecureRandom.hex(4)}@test.dev", password: "password123")
    ws = Workspace.create!(name: "Budget WS", owner: user, monthly_budget_cents: 100)
    inc = ws.incidents.create!(title: "Spend test", severity: "sev2", raw_input: "err")
    inc.investigation_runs.create!(status: "completed", mode: "live", estimated_cost_cents: 150)

    new_run = inc.investigation_runs.create!(status: "queued", mode: "live")
    Investigations::RunJob.perform_now(new_run.id)

    assert_equal "failed", new_run.reload.status
    assert_includes new_run.error_message, "budget cap"
    assert ws.audit_events.where(action: "workspace.budget_exceeded").exists?
  end

  test "retention prune job removes expired runs without touching approved runbooks" do
    user = User.create!(name: "Ret Owner", email_address: "ret-#{SecureRandom.hex(4)}@test.dev", password: "password123")
    ws = Workspace.create!(name: "Ret WS", owner: user, retention_days: 30)
    inc = ws.incidents.create!(title: "Old inc", severity: "sev3", raw_input: "old")
    old_run = inc.investigation_runs.create!(status: "completed", mode: "replay")
    old_run.update_column(:created_at, 45.days.ago)
    fresh_run = inc.investigation_runs.create!(status: "completed", mode: "replay")

    rb = ws.runbooks.create!(title: "Keeper Runbook", status: "approved", approved_by: user, approved_at: 45.days.ago)

    Retention::PruneJob.perform_now

    assert_not InvestigationRun.exists?(old_run.id)
    assert InvestigationRun.exists?(fresh_run.id)
    assert Runbook.exists?(rb.id)
    assert ws.audit_events.where(action: "retention.runs_pruned").exists?
  end

  test "runbook archive/restore toggles /mcp visibility, revision diff renders, and audit export downloads valid JSON" do
    post registration_path, params: {
      workspace_name: "Gov Ops",
      user: {
        name: "Gov Admin",
        email_address: "gov-#{SecureRandom.hex(4)}@ops.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    ws = Workspace.find_by!(name: "Gov Ops")
    user = ws.owner

    rb = ws.runbooks.create!(title: "Cache Recovery", status: "approved", approved_by: user, approved_at: Time.current)
    rev1 = rb.revisions.create!(version_number: 1, summary: "First version", approved_by: user, approved_at: 1.hour.ago)
    rev2 = rb.revisions.create!(version_number: 2, summary: "Second improved version", approved_by: user, approved_at: Time.current)
    rb.update!(current_revision: rev2)

    # Compare v1 vs v2
    get runbook_path(rb, version: 2, compare: 1)
    assert_response :success
    assert_includes response.body, "Comparing v1 vs v2"

    # Archive removes from /mcp
    post archive_runbook_path(rb)
    assert_equal "archived", rb.reload.status

    token = ws.mcp_api_tokens.create!(name: "MCP Check", scopes: [ "mcp:read" ])
    post "/mcp",
      params: { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "list_runbooks", arguments: {} } }.to_json,
      headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{token.raw_token}" }
    assert_empty JSON.parse(response.body).dig("result", "structuredContent", "runbooks")

    # Restore brings back to /mcp
    post restore_runbook_path(rb)
    assert_equal "approved", rb.reload.status

    # Create outbound webhook & verify SSRF blocks localhost on delivery
    post notification_webhooks_path, params: {
      notification_webhook: { name: "Local Test", webhook_type: "slack", endpoint_url: "http://127.0.0.1:9999/hook" },
      events: [ "runbook.approved" ]
    }
    wh = ws.notification_webhooks.last
    post test_delivery_notification_webhook_path(wh)
    assert_includes wh.reload.last_error, "Blocked private/internal IP"

    # Update governance settings & export audit log JSON
    patch workspace_path(ws), params: { name: "Gov Ops", monthly_budget_dollars: "50", retention_days: 60 }
    assert_equal 5000, ws.reload.monthly_budget_cents
    assert_equal 60, ws.retention_days

    get audit_export_path
    assert_response :success
    exported = JSON.parse(response.body)
    assert_equal true, exported["chain_valid"]
    assert exported["event_count"] >= 3
  end
end
