require "test_helper"

class ApiDocsAndSharingTest < ActionDispatch::IntegrationTest
  test "public /docs page renders API and MCP documentation" do
    get docs_path
    assert_response :success
    assert_includes response.body, "POST /mcp"
    assert_includes response.body, "GET /api/v1/runbooks"
  end

  test "public shareable runbook link works while approved and 404s when archived or revoked" do
    post registration_path, params: {
      workspace_name: "Share Ops",
      user: {
        name: "Sharer",
        email_address: "share-#{SecureRandom.hex(4)}@ops.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    ws = Workspace.find_by!(name: "Share Ops")
    user = ws.owner

    rb = ws.runbooks.create!(title: "Shared DB Recovery", status: "approved", approved_by: user, approved_at: Time.current)
    rev = rb.revisions.create!(
      version_number: 1,
      summary: "Restore connection pool.",
      verification_checks: [ { "check" => "Pool size >= 25", "expected_outcome" => "0 timeouts" } ],
      approved_by: user,
      approved_at: Time.current
    )
    rb.update!(current_revision: rev)

    # Enable public link
    post toggle_share_runbook_path(rb)
    token = rb.reload.public_share_token
    assert token.present?

    # Accessible without authentication
    delete session_path
    get shared_runbook_path(token)
    assert_response :success
    assert_includes response.body, "Shared DB Recovery"
    assert_includes response.body, "Pool size &gt;= 25"

    # Archiving immediately invalidates public share link
    rb.update!(status: "archived")
    get shared_runbook_path(token)
    assert_response :not_found

    # Restoring and revoking also invalidates
    rb.update!(status: "approved")
    rb.disable_public_share!
    get shared_runbook_path(token)
    assert_response :not_found
  end

  test "REST v1 read endpoints enforce bearer auth, tenant isolation, and draft exclusion" do
    user = User.create!(name: "API Owner", email_address: "api-#{SecureRandom.hex(4)}@ops.dev", password: "password123")
    ws = Workspace.create!(name: "API WS", owner: user)
    token = ws.mcp_api_tokens.create!(name: "Read Token", scopes: [ "mcp:read" ])

    inc = ws.incidents.create!(title: "API Incident", severity: "sev1", raw_input: "err")
    run1 = inc.investigation_runs.create!(status: "completed", mode: "replay", step_count: 2)
    run2 = inc.investigation_runs.create!(status: "completed", mode: "live", step_count: 4)

    rb = ws.runbooks.create!(title: "API Runbook", status: "approved", approved_by: user, approved_at: Time.current)
    rev = rb.revisions.create!(version_number: 1, summary: "API summary", approved_by: user, approved_at: Time.current)
    rb.update!(current_revision: rev)
    ws.runbooks.create!(title: "API Draft", status: "draft")

    # Unauthorized without token
    get api_v1_runbooks_path
    assert_response :unauthorized

    headers = { "Authorization" => "Bearer #{token.raw_token}" }

    get api_v1_runbooks_path, headers: headers
    assert_response :success
    slugs = JSON.parse(response.body)["runbooks"].map { |r| r["slug"] }
    assert_equal [ rb.slug ], slugs

    get api_v1_runbook_path(rb.slug), headers: headers
    assert_response :success
    assert_includes JSON.parse(response.body)["markdown"], "API Runbook"

    get api_v1_incidents_path, headers: headers
    assert_response :success
    assert_equal [ inc.id ], JSON.parse(response.body)["incidents"].map { |i| i["id"] }

    get api_v1_incident_path(inc), headers: headers
    assert_response :success
    assert_equal run2.id, JSON.parse(response.body).dig("latest_run", "id")

    # Verify side-by-side run comparison renders cleanly for authenticated user
    WorkspaceMembership.create!(workspace: ws, user: user, role: "owner")
    post session_path, params: { email_address: user.email_address, password: "password123" }
    get incident_path(inc, run_id: run2.id, compare_run_id: run1.id)
    assert_response :success
    assert_includes response.body, "Side-by-Side Run Comparison"
  end
end
