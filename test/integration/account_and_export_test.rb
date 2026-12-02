require "test_helper"

class AccountAndExportTest < ActionDispatch::IntegrationTest
  test "account profile update, password change revokes other sessions, and session revocation works" do
    post registration_path, params: {
      workspace_name: "Account Ops",
      user: {
        name: "Original Name",
        email_address: "acct-#{SecureRandom.hex(4)}@ops.dev",
        password: "oldpassword123",
        password_confirmation: "oldpassword123"
      }
    }
    user = User.find_by!(name: "Original Name")
    other_session = user.sessions.create!(ip_address: "203.0.113.5", user_agent: "OtherBrowser/1.0")

    get account_path
    assert_response :success
    assert_includes response.body, "203.0.113.5"

    patch account_path, params: { user: { name: "Updated Name" } }
    assert_redirected_to account_path
    assert_equal "Updated Name", user.reload.name

    patch update_password_account_path, params: {
      current_password: "oldpassword123",
      password: "newpassword456",
      password_confirmation: "newpassword456"
    }
    assert_redirected_to account_path
    assert_not Session.exists?(other_session.id)
    assert User.authenticate_by(email_address: user.email_address, password: "newpassword456")

    extra = user.sessions.create!(ip_address: "198.51.100.2", user_agent: "Phone/1.0")
    delete revoke_session_account_path(extra)
    assert_redirected_to account_path
    assert_not Session.exists?(extra.id)
  end

  test "export_all downloads consolidated markdown of approved runbooks only" do
    post registration_path, params: {
      workspace_name: "Export Ops",
      user: {
        name: "Exporter",
        email_address: "exp-#{SecureRandom.hex(4)}@ops.dev",
        password: "password123",
        password_confirmation: "password123"
      }
    }
    ws = Workspace.find_by!(name: "Export Ops")
    user = ws.owner

    rb1 = ws.runbooks.create!(title: "Approved Playbook One", status: "approved", approved_by: user, approved_at: Time.current)
    rev1 = rb1.revisions.create!(version_number: 1, summary: "Approved summary", approved_by: user, approved_at: Time.current)
    rb1.update!(current_revision: rev1)

    ws.runbooks.create!(title: "Secret Unapproved Draft", status: "draft")
    ws.runbooks.create!(title: "Archived Old Playbook", status: "archived")

    get export_all_runbooks_path
    assert_response :success
    assert_includes response.headers["Content-Type"], "text/markdown"
    assert_includes response.body, "Approved Playbook One"
    refute_includes response.body, "Secret Unapproved Draft"
    refute_includes response.body, "Archived Old Playbook"
  end

  test "github oauth endpoint redirects gracefully when unconfigured" do
    get auth_github_path
    assert_redirected_to new_session_path
  end
end
