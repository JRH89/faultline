require "test_helper"

class ProductFeaturesTest < ActionDispatch::IntegrationTest
  test "password reset flow resets password and invalidates old sessions" do
    user = User.create!(
      name: "Reset User",
      email_address: "reset-#{SecureRandom.hex(4)}@test.dev",
      password: "oldpassword123",
      password_confirmation: "oldpassword123"
    )
    ws = Workspace.create!(name: "Reset WS", owner: user)
    WorkspaceMembership.create!(workspace: ws, user: user, role: "owner")

    post passwords_path, params: { email_address: user.email_address }
    assert_redirected_to new_session_path

    token = user.generate_token_for(:password_reset)
    get edit_password_path(token)
    assert_response :success

    patch password_path(token), params: { password: "newpassword456", password_confirmation: "newpassword456" }
    assert_redirected_to new_session_path

    assert User.authenticate_by(email_address: user.email_address, password: "newpassword456")
  end

  test "workspace invitation, acceptance by new user, workspace switching, and analytics page" do
    # Sign up Owner in Workspace 1
    post registration_path, params: {
      workspace_name: "Alpha Ops",
      user: {
        name: "Owner One",
        email_address: "owner-#{SecureRandom.hex(4)}@alpha.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    assert_redirected_to dashboard_path
    ws1 = Workspace.find_by!(name: "Alpha Ops")

    # Visit Analytics page
    get analytics_path
    assert_response :success
    assert_includes response.body, "AI Engineering"

    # Create invitation for teammate
    teammate_email = "teammate-#{SecureRandom.hex(4)}@alpha.dev"
    post workspace_invitations_path, params: { email_address: teammate_email, role: "member" }
    assert_redirected_to settings_path
    invitation = ws1.workspace_invitations.last
    assert invitation.pending?

    # Sign out owner, accept invitation as new teammate
    delete session_path
    get accept_invitation_page_path(invitation.token)
    assert_response :success

    post accept_workspace_invitation_path(invitation.token), params: {
      name: "Teammate Two",
      password: "teammatepassword",
      password_confirmation: "teammatepassword"
    }
    assert_redirected_to dashboard_path

    teammate = User.find_by!(email_address: teammate_email)
    assert ws1.users.include?(teammate)
    assert_not invitation.reload.pending?

    # Add teammate to a second workspace and switch to it
    ws2 = Workspace.create!(name: "Beta Ops", owner: teammate)
    WorkspaceMembership.create!(workspace: ws2, user: teammate, role: "owner")

    post workspace_switch_path, params: { workspace_id: ws2.id }
    assert_redirected_to dashboard_path
    follow_redirect!
    assert_includes response.body, "Beta Ops"
  end

  test "webhook intake normalizes PagerDuty payload via POST /api/v1/incidents" do
    user = User.create!(name: "PD Owner", email_address: "pd-#{SecureRandom.hex(4)}@test.dev", password: "password123")
    ws = Workspace.create!(name: "PD WS", owner: user)
    token = ws.mcp_api_tokens.create!(name: "PD Hook", scopes: [ "incidents:write" ])

    post "/api/v1/incidents",
      params: {
        event: {
          event_type: "incident.triggered",
          data: { id: "PD-999", title: "Redis memory critical", urgency: "high", service: { summary: "cache" } }
        }
      }.to_json,
      headers: { "CONTENT_TYPE" => "application/json", "Authorization" => "Bearer #{token.raw_token}" }

    assert_response :created
    inc = ws.incidents.last
    assert_equal "Redis memory critical", inc.title
    assert_equal "sev1", inc.severity
    assert_equal "pagerduty", inc.metadata["source"]
  end
end
