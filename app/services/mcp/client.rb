require "json"
require "timeout"

module Mcp
  class Client
    MAX_OUTPUT_BYTES = 12_288
    TOOL_TIMEOUT_SECONDS = 10

    ToolSpec = Data.define(:server_name, :name, :description, :input_schema, :external_config)
    ToolResult = Data.define(:server_name, :tool_name, :status, :payload, :excerpt, :duration_ms, :error_message)

    def initialize(investigation_run)
      @run = investigation_run
      @workspace = investigation_run.workspace
      @internal_server = Mcp::InternalServer.new(investigation_run)
      @tool_index = {}
    end

    def discover_tools
      @tool_index = {}
      specs = []

      # 1. Bundled internal read-only MCP server
      resp = @internal_server.handle_jsonrpc({ "jsonrpc" => "2.0", "id" => "discover-internal", "method" => "tools/list", "params" => {} })
      (resp.dig("result", "tools") || []).each do |tool|
        spec = ToolSpec.new(
          server_name: Mcp::InternalServer::SERVER_NAME,
          name: tool["name"],
          description: tool["description"],
          input_schema: tool["inputSchema"],
          external_config: nil
        )
        @tool_index[spec.name] = spec
        specs << spec
      end

      # 2. Enabled external read-only MCP servers (strictly filtered by allowed_tools)
      @workspace.mcp_server_configs.enabled.each do |config|
        begin
          ext_tools = Mcp::ExternalClient.new(config).list_tools
          ext_tools.each do |tool|
            scoped_name = @tool_index.key?(tool["name"]) ? "#{config.name.parameterize}_#{tool['name']}" : tool["name"]
            spec = ToolSpec.new(
              server_name: config.name,
              name: scoped_name,
              description: "[#{config.name}] #{tool['description']}",
              input_schema: tool["inputSchema"] || { "type" => "object", "properties" => {} },
              external_config: config
            )
            @tool_index[spec.name] = spec
            specs << spec
          end
        rescue StandardError => e
          Rails.logger.warn("[Mcp::Client] Failed to discover tools from #{config.name}: #{e.message}")
        end
      end

      specs
    end

    def call_tool(name:, arguments: {})
      discover_tools if @tool_index.empty?
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      spec = @tool_index[name.to_s]

      unless spec
        duration_ms = elapsed_ms(started)
        return ToolResult.new(
          server_name: "policy",
          tool_name: name.to_s,
          status: "denied",
          payload: { "error" => "Tool '#{name}' is not in the read-only allowlist" },
          excerpt: "Denied: Tool '#{name}' is not in the read-only allowlist",
          duration_ms: duration_ms,
          error_message: "Tool '#{name}' is not in the read-only allowlist"
        )
      end

      raw_response = Timeout.timeout(TOOL_TIMEOUT_SECONDS) do
        if spec.external_config.nil?
          @internal_server.handle_jsonrpc({
            "jsonrpc" => "2.0",
            "id" => SecureRandom.uuid,
            "method" => "tools/call",
            "params" => { "name" => spec.name, "arguments" => arguments || {} }
          })
        else
          Mcp::ExternalClient.new(spec.external_config).call_tool(name: spec.name, arguments: arguments || {})
        end
      end

      duration_ms = elapsed_ms(started)

      if raw_response["error"].present?
        err_msg = raw_response.dig("error", "message").to_s
        status = raw_response.dig("error", "code") == -32003 ? "denied" : "error"
        return ToolResult.new(
          server_name: spec.server_name,
          tool_name: spec.name,
          status: status,
          payload: { "error" => err_msg },
          excerpt: err_msg.truncate(400),
          duration_ms: duration_ms,
          error_message: err_msg
        )
      end

      structured = raw_response.dig("result", "structuredContent")
      text_content = Array(raw_response.dig("result", "content")).map { |c| c["text"] }.compact.join("\n")
      payload = structured.is_a?(Hash) ? structured : { "text" => text_content }
      capped_payload, excerpt = cap_output(payload, text_content)

      ToolResult.new(
        server_name: spec.server_name,
        tool_name: spec.name,
        status: "ok",
        payload: capped_payload,
        excerpt: excerpt,
        duration_ms: duration_ms,
        error_message: nil
      )
    rescue Timeout::Error
      duration_ms = elapsed_ms(started)
      ToolResult.new(
        server_name: spec&.server_name || "unknown",
        tool_name: name.to_s,
        status: "error",
        payload: { "error" => "Tool call timed out after #{TOOL_TIMEOUT_SECONDS}s" },
        excerpt: "Timed out after #{TOOL_TIMEOUT_SECONDS}s",
        duration_ms: duration_ms,
        error_message: "Tool call timed out after #{TOOL_TIMEOUT_SECONDS}s"
      )
    rescue StandardError => e
      duration_ms = elapsed_ms(started)
      ToolResult.new(
        server_name: spec&.server_name || "unknown",
        tool_name: name.to_s,
        status: "error",
        payload: { "error" => e.message },
        excerpt: e.message.truncate(400),
        duration_ms: duration_ms,
        error_message: e.message
      )
    end

    private

    def elapsed_ms(started)
      ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    end

    def cap_output(payload, text_content)
      json_str = JSON.generate(payload)
      if json_str.bytesize > MAX_OUTPUT_BYTES
        truncated_text = text_content.byteslice(0, MAX_OUTPUT_BYTES - 256).to_s.scrub("")
        capped = { "truncated" => true, "text" => "#{truncated_text}\n... [truncated to 12KB]" }
        [ capped, truncated_text.truncate(500) ]
      else
        excerpt = (text_content.presence || json_str).truncate(500)
        [ payload, excerpt ]
      end
    end
  end
end
