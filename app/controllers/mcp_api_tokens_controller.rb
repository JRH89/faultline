class McpApiTokensController < ApplicationController
  def create
    scopes = Array(params[:scopes]).presence || [ "mcp:read" ]
    token = current_workspace.mcp_api_tokens.new(name: params[:name], scopes: scopes)

    if token.save
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "mcp_token.created",
        resource: token,
        metadata: { name: token.name, prefix: token.token_prefix, scopes: token.scopes }
      )
      flash[:new_raw_token] = token.raw_token
      redirect_to settings_path, notice: "API token created. Copy it now — it will not be shown again."
    else
      redirect_to settings_path, alert: token.errors.full_messages.to_sentence
    end
  end

  def destroy
    token = current_workspace.mcp_api_tokens.find(params[:id])
    token.revoke!
    AuditEvent.record!(
      workspace: current_workspace,
      actor: current_user,
      action: "mcp_token.revoked",
      resource: token,
      metadata: { name: token.name, prefix: token.token_prefix }
    )
    redirect_to settings_path, notice: "Token '#{token.name}' revoked."
  end
end
