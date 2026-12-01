require "test_helper"

class McpControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user_a = User.create!(name: "Alice", email_address: "alice-#{SecureRandom.hex(4)}@test.dev", password: "password123")
    @ws_a = Workspace.create!(name: "Workspace A", owner: @user_a)
    @token_a = @ws_a.mcp_api_tokens.create!(name: "Claude Code A", scopes: [ "mcp:read" ])
    @raw_token_a = @token_a.raw_token

    @user_b = User.create!(name: "Bob", email_address: "bob-#{SecureRandom.hex(4)}@test.dev", password: "password123")
    @ws_b = Workspace.create!(name: "Workspace B", owner: @user_b)

    # Approved runbook in Workspace A
    @resolved_inc_a = @ws_a.incidents.create!(
      title: "Redis cache stampede in prod",
      severity: "sev1",
      status: "resolved",
      raw_input: "Redis stampede 503"
    )
    @open_inc_a = @ws_a.incidents.create!(
      title: "Unresolved open incident",
      severity: "sev2",
      status: "open",
      raw_input: "Still investigating"
    )

    @approved_rb_a = @ws_a.runbooks.create!(
      title: "Redis Stampede Recovery",
      slug: "redis-stampede-recovery",
      status: "approved",
      tags: %w[redis sev1],
      source_incident: @resolved_inc_a,
      approved_by: @user_a,
      approved_at: Time.current
    )
    rev_a = @approved_rb_a.revisions.create!(
      version_number: 1,
      summary: "Restore distributed mutex lock in ProductCache.",
      verification_checks: [ { "check" => "503 rate", "expected_outcome" => "0%" } ],
      approved_by: @user_a,
      approved_at: Time.current
    )
    @approved_rb_a.update!(current_revision: rev_a)
    @approved_rb_a.refresh_search_vector!

    # Draft runbook in Workspace A (must NEVER be exposed via /mcp)
    @draft_rb_a = @ws_a.runbooks.create!(
      title: "Secret Unapproved Draft",
      slug: "secret-draft",
      status: "draft"
    )

    # Approved runbook in Workspace B (must NEVER leak to Workspace A token)
    @approved_rb_b = @ws_b.runbooks.create!(
      title: "Other Tenant Runbook",
      slug: "other-tenant-runbook",
      status: "approved",
      approved_by: @user_b,
      approved_at: Time.current
    )
  end

  test "rejects missing, invalid, revoked, or wrong-scope bearer tokens" do
    post "/mcp", params: { jsonrpc: "2.0", id: 1, method: "ping" }.to_json, headers: { "CONTENT_TYPE" => "application/json" }
    assert_response :unauthorized

    post "/mcp", params: { jsonrpc: "2.0", id: 1, method: "ping" }.to_json,
      headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer flt_live_invalid" }
    assert_response :unauthorized

    webhook_only = @ws_a.mcp_api_tokens.create!(name: "Webhook Only", scopes: [ "incidents:write" ])
    post "/mcp", params: { jsonrpc: "2.0", id: 1, method: "ping" }.to_json,
      headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{webhook_only.raw_token}" }
    assert_response :unauthorized

    @token_a.revoke!
    post "/mcp", params: { jsonrpc: "2.0", id: 1, method: "ping" }.to_json,
      headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{@raw_token_a}" }
    assert_response :unauthorized
  end

  test "supports initialize, notifications/initialized, ping, and tools/list" do
    post "/mcp",
      params: { jsonrpc: "2.0", id: 1, method: "initialize", params: {} }.to_json,
      headers: auth_headers
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "faultline", body.dig("result", "serverInfo", "name")

    post "/mcp",
      params: { jsonrpc: "2.0", method: "notifications/initialized" }.to_json,
      headers: auth_headers
    assert_response :accepted

    post "/mcp",
      params: { jsonrpc: "2.0", id: 2, method: "tools/list" }.to_json,
      headers: auth_headers
    assert_response :success
    tool_names = JSON.parse(response.body).dig("result", "tools").map { |t| t["name"] }
    assert_equal %w[list_runbooks search_runbooks get_runbook search_incidents], tool_names
  end

  test "tools/call enforces tenant isolation, draft exclusion, and records audit event" do
    # list_runbooks returns ONLY approved runbooks in Workspace A
    post "/mcp",
      params: { jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "list_runbooks", arguments: {} } }.to_json,
      headers: auth_headers
    assert_response :success
    slugs = JSON.parse(response.body).dig("result", "structuredContent", "runbooks").map { |r| r["slug"] }
    assert_equal [ "redis-stampede-recovery" ], slugs

    # get_runbook blocks draft runbook
    post "/mcp",
      params: { jsonrpc: "2.0", id: 4, method: "tools/call", params: { name: "get_runbook", arguments: { slug: "secret-draft" } } }.to_json,
      headers: auth_headers
    assert_response :success
    assert JSON.parse(response.body)["error"].present?

    # get_runbook blocks other tenant's approved runbook
    post "/mcp",
      params: { jsonrpc: "2.0", id: 5, method: "tools/call", params: { name: "get_runbook", arguments: { slug: "other-tenant-runbook" } } }.to_json,
      headers: auth_headers
    assert_response :success
    assert JSON.parse(response.body)["error"].present?

    # get_runbook succeeds for approved runbook in Workspace A
    post "/mcp",
      params: { jsonrpc: "2.0", id: 6, method: "tools/call", params: { name: "get_runbook", arguments: { slug: "redis-stampede-recovery" } } }.to_json,
      headers: auth_headers
    assert_response :success
    rb_content = JSON.parse(response.body).dig("result", "structuredContent")
    assert_includes rb_content["markdown"], "Redis Stampede Recovery"

    # search_incidents returns ONLY resolved incidents
    post "/mcp",
      params: { jsonrpc: "2.0", id: 7, method: "tools/call", params: { name: "search_incidents", arguments: { query: "stampede" } } }.to_json,
      headers: auth_headers
    assert_response :success
    inc_ids = JSON.parse(response.body).dig("result", "structuredContent", "incidents").map { |i| i["id"] }
    assert_equal [ @resolved_inc_a.id ], inc_ids

    # Token last_used_at updated and AuditEvent written
    assert @token_a.reload.last_used_at.present?
    assert @ws_a.audit_events.where(action: "mcp.tool_called").exists?
    assert AuditEvent.verify_chain(@ws_a)
  end

  private

  def auth_headers
    {
      "CONTENT_TYPE" => "application/json",
      "Authorization" => "Bearer #{@raw_token_a}"
    }
  end
end
