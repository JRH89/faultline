class McpServerConfigsController < ApplicationController
  def create
    config = current_workspace.mcp_server_configs.new(mcp_server_params)
    config.allowed_tools = parse_allowed_tools(params.dig(:mcp_server_config, :allowed_tools_csv))

    if config.save
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "mcp_server.created",
        resource: config,
        metadata: { name: config.name, allowed_tools: config.allowed_tools }
      )
      redirect_to settings_path, notice: "External MCP server '#{config.name}' saved."
    else
      redirect_to settings_path, alert: config.errors.full_messages.to_sentence
    end
  end

  def update
    config = current_workspace.mcp_server_configs.find(params[:id])
    config.update!(enabled: !config.enabled?)
    redirect_to settings_path, notice: "External MCP server '#{config.name}' #{config.enabled? ? 'enabled' : 'disabled'}."
  end

  def destroy
    config = current_workspace.mcp_server_configs.find(params[:id])
    config.destroy!
    redirect_to settings_path, notice: "External MCP server '#{config.name}' deleted."
  end

  private

  def mcp_server_params
    params.require(:mcp_server_config).permit(:name, :endpoint_url, :auth_header_name, :auth_token, :enabled)
  end

  def parse_allowed_tools(csv)
    csv.to_s.split(/[,\n]/).map(&:strip).reject(&:blank?).uniq
  end
end
