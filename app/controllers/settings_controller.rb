class SettingsController < ApplicationController
  def show
    @repository_sources = current_workspace.repository_sources.order(created_at: :desc)
    @mcp_server_configs = current_workspace.mcp_server_configs.order(created_at: :desc)
    @mcp_api_tokens = current_workspace.mcp_api_tokens.order(created_at: :desc)
    @notification_webhooks = current_workspace.notification_webhooks.order(created_at: :desc)
    @audit_events = current_workspace.audit_events.recent.limit(25)
    @memberships = current_workspace.workspace_memberships.includes(:user).order(:created_at)
    @pending_invitations = current_workspace.workspace_invitations.pending.order(created_at: :desc)
    @chain_valid = AuditEvent.verify_chain(current_workspace)
    @new_raw_token = flash[:new_raw_token]
    @new_invite_url = flash[:new_invite_url]
  end

  def audit_export
    events = current_workspace.audit_events.order(id: :asc).map do |ev|
      {
        id: ev.id,
        created_at: ev.created_at.utc.iso8601(6),
        actor_type: ev.actor_type,
        actor_id: ev.actor_id,
        action: ev.action,
        resource_type: ev.resource_type,
        resource_id: ev.resource_id,
        metadata: ev.metadata,
        previous_hash: ev.previous_hash,
        entry_hash: ev.entry_hash
      }
    end

    bundle = {
      workspace: { id: current_workspace.id, name: current_workspace.name, slug: current_workspace.slug },
      exported_at: Time.current.utc.iso8601,
      chain_valid: AuditEvent.verify_chain(current_workspace),
      event_count: events.length,
      events: events
    }

    send_data(
      JSON.pretty_generate(bundle),
      filename: "#{current_workspace.slug}-audit-log-#{Date.current.iso8601}.json",
      type: "application/json; charset=utf-8",
      disposition: "attachment"
    )
  end
end
