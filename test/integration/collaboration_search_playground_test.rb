require "test_helper"

class CollaborationSearchPlaygroundTest < ActionDispatch::IntegrationTest
  test "incident comments, resolve/reopen, global search tenant isolation, and MCP playground" do
    post registration_path, params: {
      workspace_name: "Ops Alpha",
      user: {
        name: "OnCall One",
        email_address: "oncall-#{SecureRandom.hex(4)}@ops.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    ws = Workspace.find_by!(name: "Ops Alpha")
    user = ws.owner

    # Separate tenant workspace to verify search isolation
    other_user = User.create!(name: "Other", email_address: "other-#{SecureRandom.hex(4)}@ops.dev", password: "password123")
    other_ws = Workspace.create!(name: "Other Tenant", owner: other_user)
    other_ws.incidents.create!(title: "Secret Other Tenant Outage", severity: "sev1", raw_input: "classified")

    inc = ws.incidents.create!(title: "Checkout Redis Latency", severity: "sev2", raw_input: "Redis timeout")
    rb = ws.runbooks.create!(title: "Redis Timeout Playbook", status: "approved", approved_by: user, approved_at: Time.current)
    rev = rb.revisions.create!(version_number: 1, summary: "Restart redis sentinel", approved_by: user, approved_at: Time.current)
    rb.update!(current_revision: rev)
    ws.runbooks.create!(title: "Hidden Draft Playbook", status: "draft")

    # Add & delete on-call comment
    post incident_incident_comments_path(inc), params: { body: "Confirmed elevated p99 on replica-2" }
    assert_redirected_to incident_path(inc)
    comment = inc.incident_comments.last
    assert_equal "Confirmed elevated p99 on replica-2", comment.body

    delete incident_incident_comment_path(inc, comment)
    assert_redirected_to incident_path(inc)
    assert_equal 0, inc.incident_comments.count

    # Resolve & reopen
    post resolve_incident_path(inc)
    assert_equal "resolved", inc.reload.status

    post reopen_incident_path(inc)
    assert_equal "open", inc.reload.status

    # Global Cmd+K search finds own records and NEVER leaks other tenant
    get search_path, params: { q: "Redis" }, headers: { "Accept" => "application/json" }
    assert_response :success
    json = JSON.parse(response.body)
    assert_equal [ inc.id ], json["incidents"].map { |i| i["id"] }
    assert_equal [ rb.slug ], json["runbooks"].map { |r| r["slug"] }

    get search_path, params: { q: "Secret" }, headers: { "Accept" => "application/json" }
    assert_empty JSON.parse(response.body)["incidents"]

    # Interactive MCP Playground returns only approved runbooks
    get mcp_playground_path
    assert_response :success

    post execute_mcp_playground_path, params: {
      rpc_method: "tools/call",
      tool_name: "list_runbooks",
      arguments_json: "{}"
    }
    assert_response :success
    assert_includes response.body, rb.slug
    refute_includes response.body, "Hidden Draft Playbook"

    # Delete incident
    delete incident_path(inc)
    assert_redirected_to incidents_path
    assert_not Incident.exists?(inc.id)
  end
end
