class McpController < ActionController::API
  rate_limit to: 120, within: 1.minute, only: :create, with: -> {
    render json: { jsonrpc: "2.0", id: nil, error: { code: -32029, message: "Rate limit exceeded" } }, status: :too_many_requests
  }
  before_action :authenticate_mcp_token!

  def create
    payload = parse_json_body
    if payload.nil?
      return render json: { jsonrpc: "2.0", id: nil, error: { code: -32700, message: "Parse error" } }, status: :bad_request
    end

    server = Mcp::KnowledgeServer.new(workspace: @mcp_token.workspace, token: @mcp_token)
    response_body = server.handle(payload)

    if response_body.nil?
      head :accepted
    else
      render json: response_body, status: :ok
    end
  end

  private

  def authenticate_mcp_token!
    auth_header = request.headers["Authorization"].to_s
    bearer = auth_header.start_with?("Bearer ") ? auth_header.delete_prefix("Bearer ").strip : nil
    @mcp_token = McpApiToken.authenticate(bearer, required_scope: "mcp:read")

    unless @mcp_token
      render json: {
        jsonrpc: "2.0",
        id: nil,
        error: { code: -32001, message: "Unauthorized: valid Bearer token with mcp:read scope required" }
      }, status: :unauthorized
    end
  end

  def parse_json_body
    raw = request.raw_post
    return nil if raw.blank?

    JSON.parse(raw)
  rescue JSON::ParserError
    nil
  end
end
