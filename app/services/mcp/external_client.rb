require "json"
require "net/http"

module Mcp
  class ExternalClient
    TIMEOUT_SECONDS = 10

    def initialize(server_config)
      @config = server_config
    end

    def list_tools
      response = post_jsonrpc("tools/list", {})
      tools = response.dig("result", "tools") || []
      allowed = @config.allowed_tool_names
      tools.select { |t| allowed.include?(t["name"].to_s) }
    end

    def call_tool(name:, arguments: {})
      unless @config.allows_tool?(name)
        raise SecurityError, "Tool '#{name}' is not in the allowlist for #{@config.name}"
      end

      post_jsonrpc("tools/call", { "name" => name.to_s, "arguments" => arguments })
    end

    private

    def post_jsonrpc(method_name, params)
      uri = Mcp::SsrfGuard.validate_url!(@config.endpoint_url)

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = TIMEOUT_SECONDS
      http.read_timeout = TIMEOUT_SECONDS

      request = Net::HTTP::Post.new(uri.request_uri)
      request["Content-Type"] = "application/json"
      request["Accept"] = "application/json"
      if @config.auth_token.present? && @config.auth_header_name.present?
        request[@config.auth_header_name] = @config.auth_token
      end

      request.body = JSON.generate({
        "jsonrpc" => "2.0",
        "id" => SecureRandom.uuid,
        "method" => method_name,
        "params" => params
      })

      response = http.request(request)
      unless response.is_a?(Net::HTTPSuccess)
        raise "External MCP server #{@config.name} returned HTTP #{response.code}"
      end

      JSON.parse(response.body)
    end
  end
end
