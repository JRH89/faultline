class SettingsController < ApplicationController
  def show
    @repository_sources = current_workspace.repository_sources.order(created_at: :desc)
    @mcp_server_configs = current_workspace.mcp_server_configs.order(created_at: :desc)
    @mcp_api_tokens = current_workspace.mcp_api_tokens.order(created_at: :desc)
    @audit_events = current_workspace.audit_events.recent.limit(25)
    @memberships = current_workspace.workspace_memberships.includes(:user).order(:created_at)
    @pending_invitations = current_workspace.workspace_invitations.pending.order(created_at: :desc)
    @chain_valid = AuditEvent.verify_chain(current_workspace)
    @new_raw_token = flash[:new_raw_token]
    @new_invite_url = flash[:new_invite_url]
  end
end
