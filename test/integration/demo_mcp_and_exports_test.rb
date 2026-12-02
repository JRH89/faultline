require "test_helper"

class DemoMcpAndExportsTest < ActionDispatch::IntegrationTest
  test "public /demo/mcp_preview executes live JSON-RPC 2.0 MCP calls without authentication" do
    post demo_mcp_preview_path, params: { preset: "tools_list" }
    assert_response :success
    assert_includes response.body, "search_runbooks"
    assert_includes response.body, "list_runbooks"
    assert_includes response.body, "get_runbook"

    post demo_mcp_preview_path, params: { preset: "list_runbooks" }
    assert_response :success
    assert_includes response.body, "redis-cache-stampede-mitigation"

    post demo_mcp_preview_path, params: { preset: "get_runbook" }
    assert_response :success
    assert_includes response.body, "Redis Cache Stampede Mitigation"
    assert_includes response.body, "with_lock"
  end

  test "incidents CSV export respects filters, workspace isolation, and formula escaping" do
    post registration_path, params: {
      workspace_name: "CSV Ops Alpha",
      user: {
        name: "Alpha SRE",
        email_address: "csv-alpha-#{SecureRandom.hex(4)}@ops.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    alpha_ws = Workspace.find_by!(name: "CSV Ops Alpha")

    other_user = User.create!(name: "Beta SRE", email_address: "csv-beta-#{SecureRandom.hex(4)}@ops.dev", password: "password123")
    beta_ws = Workspace.create!(name: "CSV Ops Beta", owner: other_user)
    beta_ws.incidents.create!(title: "Secret Beta Incident", severity: "sev1", raw_input: "secret")

    inc_open = alpha_ws.incidents.create!(title: "=SUM(A1:A2) Redis Spike", severity: "sev1", status: "open", raw_input: "err")
    inc_resolved = alpha_ws.incidents.create!(title: "Resolved Pool Alert", severity: "sev2", status: "resolved", raw_input: "timeout")
    inc_resolved.investigation_runs.create!(
      status: "completed",
      mode: "replay",
      completed_at: inc_resolved.created_at + 45.seconds,
      verification_summary: { "total" => 4, "verified" => 4, "rate" => 100.0 }
    )

    get export_incidents_path
    assert_response :success
    assert_equal "text/csv; charset=utf-8", response.content_type

    lines = response.body.lines.map(&:strip)
    assert_equal 3, lines.size
    assert_equal "id,title,severity,status,repository,runs_count,latest_verification_rate,created_at,updated_at", lines.first
    assert_includes response.body, "'=SUM(A1:A2) Redis Spike"
    assert_includes response.body, "Resolved Pool Alert"
    refute_includes response.body, "Secret Beta Incident"

    # Filtered CSV export
    get export_incidents_path(status: "resolved")
    assert_response :success
    filtered_lines = response.body.lines.map(&:strip)
    assert_equal 2, filtered_lines.size
    assert_includes filtered_lines.second, "#{inc_resolved.id},Resolved Pool Alert,sev2,resolved,,1,100.0%"

    # Analytics renders MTTD, MTTR, and Severity Breakdown cleanly
    get analytics_path
    assert_response :success
    assert_includes response.body, "Avg Time to Draft (MTTD)"
    assert_includes response.body, "Avg Time to Resolve (MTTR)"
    assert_includes response.body, "Incidents by Severity"
    assert_includes response.body, "45.0s"
    assert_includes response.body, "1/2 incidents resolved"
    assert_not_nil inc_open

    # Quick-filter status tabs render on /incidents
    get incidents_path
    assert_response :success
    assert_includes response.body, "All"
    assert_includes response.body, "Open"
    assert_includes response.body, "Resolved"
  end

  test "manual runbook creation and freshness verification workflow" do
    post registration_path, params: {
      workspace_name: "Author Ops",
      user: {
        name: "Author SRE",
        email_address: "author-#{SecureRandom.hex(4)}@ops.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    ws = Workspace.find_by!(name: "Author Ops")

    get new_runbook_path
    assert_response :success
    assert_includes response.body, "Author Verified Runbook"

    post runbooks_path, params: {
      title: "Kafka Consumer Lag Recovery",
      tags: "kafka, lag, sev2",
      summary: "Scale consumer group replicas and verify partition assignment.",
      steps_json: [ { "title" => "Scale consumers", "instruction" => "kubectl scale deploy/worker --replicas=8" } ].to_json,
      checks_json: [ { "check" => "Consumer lag < 100", "expected_outcome" => "Lag draining steadily" } ].to_json
    }
    rb = ws.runbooks.find_by!(title: "Kafka Consumer Lag Recovery")
    assert_redirected_to runbook_path(rb)
    assert rb.approved?
    refute rb.stale?

    # Backdate approved_at to simulate a stale runbook (>90 days)
    rb.update!(approved_at: 120.days.ago)
    assert rb.stale?

    get runbooks_path
    assert_response :success
    assert_includes response.body, "stale &gt;90d"

    post verify_runbook_path(rb)
    assert_redirected_to runbook_path(rb)
    refute rb.reload.stale?
    assert ws.audit_events.exists?(action: "runbook.verified", resource_id: rb.id)
  end

  test "health endpoint and incident markdown postmortem export work cleanly" do
    get api_v1_health_path
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "ok", body["status"]
    assert_equal "ok", body["database"]

    post registration_path, params: {
      workspace_name: "Postmortem Ops",
      user: {
        name: "PM SRE",
        email_address: "pm-#{SecureRandom.hex(4)}@ops.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    ws = Workspace.find_by!(name: "Postmortem Ops")
    inc = ws.incidents.create!(title: "API Gateway 502 Spike", severity: "sev1", status: "resolved", raw_input: "502 bad gateway")
    inc.incident_comments.create!(user: ws.owner, body: "Rolled back ingress config.")

    get export_postmortem_incident_path(inc)
    assert_response :success
    assert_equal "text/markdown; charset=utf-8", response.content_type
    assert_includes response.body, "# Postmortem: API Gateway 502 Spike"
    assert_includes response.body, "Rolled back ingress config."
  end

  test "stripe webhook verifies HMAC signature and upgrades/downgrades workspace plan" do
    user = User.create!(name: "Billing Owner", email_address: "bill-#{SecureRandom.hex(4)}@ops.dev", password: "password123")
    ws = Workspace.create!(name: "Billing WS", owner: user)
    assert_equal "free", ws.plan

    prev_secret = ENV["STRIPE_WEBHOOK_SECRET"]
    ENV["STRIPE_WEBHOOK_SECRET"] = "whsec_test_faultline_123"

    payload = {
      type: "checkout.session.completed",
      data: {
        object: {
          client_reference_id: ws.id.to_s,
          customer: "cus_test_123",
          subscription: "sub_test_456"
        }
      }
    }.to_json
    ts = Time.current.to_i.to_s
    sig = OpenSSL::HMAC.hexdigest("SHA256", ENV["STRIPE_WEBHOOK_SECRET"], "#{ts}.#{payload}")

    # Invalid signature is rejected
    post api_v1_stripe_webhook_path, params: payload, headers: {
      "CONTENT_TYPE" => "application/json",
      "Stripe-Signature" => "t=#{ts},v1=deadbeef"
    }
    assert_response :unauthorized
    assert_equal "free", ws.reload.plan

    # Valid signature upgrades workspace to pro
    post api_v1_stripe_webhook_path, params: payload, headers: {
      "CONTENT_TYPE" => "application/json",
      "Stripe-Signature" => "t=#{ts},v1=#{sig}"
    }
    assert_response :success
    assert_equal "pro", ws.reload.plan
    assert_equal "sub_test_456", ws.stripe_subscription_id

    # Subscription deleted downgrades back to free
    del_payload = {
      type: "customer.subscription.deleted",
      data: { object: { id: "sub_test_456" } }
    }.to_json
    del_sig = OpenSSL::HMAC.hexdigest("SHA256", ENV["STRIPE_WEBHOOK_SECRET"], "#{ts}.#{del_payload}")
    post api_v1_stripe_webhook_path, params: del_payload, headers: {
      "CONTENT_TYPE" => "application/json",
      "Stripe-Signature" => "t=#{ts},v1=#{del_sig}"
    }
    assert_response :success
    assert_equal "free", ws.reload.plan
    assert_nil ws.stripe_subscription_id
  ensure
    ENV["STRIPE_WEBHOOK_SECRET"] = prev_secret
  end

  test "pricing page renders cleanly and opt-in plan limits block excess repos" do
    get pricing_path
    assert_response :success
    assert_includes response.body, "$49"
    assert_includes response.body, "Self-Hosted"

    post registration_path, params: {
      workspace_name: "Quota Ops",
      user: {
        name: "Quota SRE",
        email_address: "quota-#{SecureRandom.hex(4)}@ops.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    ws = Workspace.find_by!(name: "Quota Ops")
    ws.repository_sources.create!(name: "repo-1", source_type: "bundled_sample")
    ws.repository_sources.create!(name: "repo-2", source_type: "bundled_sample")

    prev = ENV["FAULTLINE_ENFORCE_PLANS"]
    ENV["FAULTLINE_ENFORCE_PLANS"] = "true"
    assert ws.repo_limit_reached?

    post repository_sources_path, params: { repository_source: { name: "repo-3", source_type: "bundled_sample" } }
    assert_redirected_to settings_path
    assert_equal 2, ws.repository_sources.count
  ensure
    ENV["FAULTLINE_ENFORCE_PLANS"] = prev
  end
end
