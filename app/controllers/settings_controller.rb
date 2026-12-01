class SettingsController < ApplicationController
  def show
    @repository_sources = current_workspace.repository_sources.order(created_at: :desc)
    @mcp_server_configs = current_workspace.mcp_server_configs.order(created_at: :desc)
    @mcp_api_tokens = current_workspace.mcp_api_tokens.order(created_at: :desc)
    @audit_events = current_workspace.audit_events.recent.limit(25)
    @chain_valid = AuditEvent.verify_chain(current_workspace)
    @new_raw_token = flash[:new_raw_token]
  end
end
