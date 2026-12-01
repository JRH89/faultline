require "test_helper"

class FaultlineEndToEndTest < ActionDispatch::IntegrationTest
  test "full flow: sign up -> connect sample repo -> create incident -> investigate -> approve -> query /mcp -> export md" do
    # 1. Sign up and create workspace
    post registration_path, params: {
      workspace_name: "Acme SRE",
      user: {
        name: "Jane SRE",
        email_address: "jane-#{SecureRandom.hex(4)}@acme.dev",
        password: "supersecretpassword",
        password_confirmation: "supersecretpassword"
      }
    }
    assert_redirected_to dashboard_path
    follow_redirect!
    assert_response :success

    workspace = Workspace.find_by!(name: "Acme SRE")

    # 2. Connect bundled sample repository
    post repository_sources_path, params: {
      repository_source: {
        name: "sample_service",
        source_type: "bundled_sample",
        default_branch: "main"
      }
    }
    assert_redirected_to settings_path
    repo = workspace.repository_sources.find_by!(name: "sample_service")
    assert_equal "ready", repo.sync_status

    # 3. Create incident & run investigation (replay mode)
    post incidents_path, params: {
      start_investigation: "1",
      mode: "replay",
      incident: {
        title: "Duplicate webhook charges under retry storm",
        severity: "sev1",
        repository_source_id: repo.id,
        raw_input: <<~LOG
          2026-12-01T10:14:02Z WARN  [WebhookController] Upstream Stripe timeout, retry #1 for evt_994812 (order_id=ord_7712, amount_cents=4900)
          2026-12-01T10:14:06Z ERROR [BillingReconciler] DUPLICATE_CHARGE detected for order_id=ord_7712: charges=[ch_1001, ch_1002] from same event evt_994812
          2026-12-01T10:14:09Z ALERT [PagerDuty] SEV1: 18 customers billed twice during webhook retry storm since deploy #418
        LOG
      }
    }
    incident = workspace.incidents.last
    run = incident.latest_run
    assert_redirected_to incident_path(incident, run_id: run.id)
    assert_equal "completed", run.status
    assert_equal "draft_ready", incident.status
    assert run.verification_summary["verified"] >= 5
    assert_equal 0, run.verification_summary["unverified"]

    # 4. Review & approve runbook
    get review_incident_path(incident, run_id: run.id)
    assert_response :success

    post approve_incident_path(incident, run_id: run.id), params: {
      title: "Duplicate Webhook Charges Recovery",
      tags: "payments, webhooks, sev1",
      summary: run.draft_payload["summary"],
      hypotheses_json: JSON.generate(run.draft_payload["root_cause_hypotheses"]),
      timeline_json: JSON.generate(run.draft_payload["timeline"]),
      steps_json: JSON.generate(run.draft_payload["runbook_steps"]),
      checks_json: JSON.generate(run.draft_payload["verification_checks"])
    }
    runbook = workspace.runbooks.last
    assert_redirected_to runbook_path(runbook)
    assert_equal "approved", runbook.status
    assert_equal "resolved", incident.reload.status

    # 5. Export Markdown
    get export_runbook_path(runbook)
    assert_response :success
    assert_includes response.headers["Content-Type"], "text/markdown"
    assert_includes response.body, "# Duplicate Webhook Charges Recovery"

    # 6. Create MCP API Token and query approved runbook via POST /mcp
    token = workspace.mcp_api_tokens.create!(name: "Integration Token", scopes: %w[mcp:read incidents:write])
    raw_token = token.raw_token

    post "/mcp",
      params: { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "get_runbook", arguments: { slug: runbook.slug } } }.to_json,
      headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{raw_token}" }
    assert_response :success
    mcp_result = JSON.parse(response.body).dig("result", "structuredContent")
    assert_equal runbook.slug, mcp_result["slug"]
    assert_includes mcp_result["markdown"], "Duplicate Webhook Charges Recovery"

    # 7. External Webhook Intake POST /api/v1/incidents
    post "/api/v1/incidents",
      params: {
        title: "Alert from Datadog",
        severity: "sev2",
        raw_input: "ERROR high latency on /api/v1/orders"
      }.to_json,
      headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{raw_token}" }
    assert_response :created

    # 8. Verify hash-chained audit trail integrity
    assert AuditEvent.verify_chain(workspace)

    # Clean up synced checkout dir
    FileUtils.rm_rf(repo.checkout_path)
  end

  test "zero-friction public /demo works without authentication" do
    get demo_path
    assert_response :success
    assert_includes response.body, "Duplicate webhook charges under retry storm"

    demo_ws = Workspace.demo_workspace
    seeded_incident = demo_ws.incidents.first

    post demo_investigate_path(seeded_incident)
    run = seeded_incident.latest_run
    assert_redirected_to demo_run_path(run)
    follow_redirect!
    assert_response :success
    assert_equal "completed", run.status
    assert_equal 0, run.verification_summary["unverified"]
  end

  test "landing page includes SEO metadata, JSON-LD, favicon, and sitemap.xml works" do
    get root_path
    assert_response :success
    assert_includes response.body, "og:image"
    assert_includes response.body, "application/ld+json"
    assert_includes response.body, "https://github.com/jrh89/faultline"
    assert_includes response.body, "https://codefrontlabs.com"
    assert_includes response.body, "Codefront Labs"
    assert_includes response.body, "/icon.svg"

    get "/sitemap.xml"
    assert_response :success
    assert_includes response.body, "<urlset"
    assert_includes response.body, "/demo"
  end
end
