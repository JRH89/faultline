require "json"

module Mcp
  class InternalServer
    SERVER_NAME = "faultline_internal".freeze
    PROTOCOL_VERSION = "2025-03-26".freeze

    TOOL_DEFINITIONS = [
      {
        "name" => "search_repo",
        "description" => "Search files in the incident's connected repository checkout using a regex or substring query (max 30 matches, skips .git and binaries).",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "query" => { "type" => "string", "description" => "Search pattern or text" },
            "glob" => { "type" => "string", "description" => "Optional file glob filter, e.g. 'app/**/*.rb'" }
          },
          "required" => [ "query" ]
        }
      },
      {
        "name" => "read_file",
        "description" => "Read up to 200 line-numbered lines from a file inside the connected repository checkout.",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "path" => { "type" => "string", "description" => "Relative file path inside the repo" },
            "start_line" => { "type" => "integer", "description" => "1-based start line (default 1)" },
            "end_line" => { "type" => "integer", "description" => "1-based end line (max 200 lines from start_line)" }
          },
          "required" => [ "path" ]
        }
      },
      {
        "name" => "recent_commits",
        "description" => "Inspect recent git commits (SHA, date, author, subject, compact diff) in the connected repository (max 20 commits).",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "limit" => { "type" => "integer", "description" => "Number of commits to return (default 10, max 20)" },
            "path" => { "type" => "string", "description" => "Optional relative path to filter commit history" }
          }
        }
      },
      {
        "name" => "slice_logs",
        "description" => "Search the incident's raw logs/input for a regex or substring and return matching line slices with surrounding context.",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "pattern" => { "type" => "string", "description" => "Regex or substring to search for in incident logs" },
            "context_lines" => { "type" => "integer", "description" => "Number of lines before and after each match (default 2, max 10)" }
          },
          "required" => [ "pattern" ]
        }
      },
      {
        "name" => "search_runbooks",
        "description" => "Search the workspace's existing approved runbooks for prior mitigations or known issues.",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "query" => { "type" => "string", "description" => "Full-text search query across approved runbooks" }
          },
          "required" => [ "query" ]
        }
      }
    ].freeze

    def initialize(investigation_run)
      @run = investigation_run
      @incident = investigation_run.incident
      repo_path = @incident.repository_source&.checkout_path
      @repo_tools = Mcp::Tools::RepoTools.new(repo_path)
      @incident_tools = Mcp::Tools::IncidentTools.new(@incident)
    end

    def allowed_tool_names
      names = %w[slice_logs search_runbooks]
      if @incident.repository_source&.checkout_path&.directory?
        names = %w[search_repo read_file recent_commits] + names
      end
      names
    end

    def handle_jsonrpc(payload)
      req_id = payload["id"]
      method_name = payload["method"]
      params = payload["params"] || {}

      case method_name
      when "initialize"
        success(req_id, {
          "protocolVersion" => PROTOCOL_VERSION,
          "capabilities" => { "tools" => {} },
          "serverInfo" => { "name" => SERVER_NAME, "version" => "1.0.0" }
        })
      when "notifications/initialized"
        nil
      when "ping"
        success(req_id, {})
      when "tools/list"
        allowed = allowed_tool_names
        tools = TOOL_DEFINITIONS.select { |t| allowed.include?(t["name"]) }
        success(req_id, { "tools" => tools })
      when "tools/call"
        tool_name = params["name"].to_s
        args = params["arguments"] || {}
        result = invoke_tool(tool_name, args)
        success(req_id, {
          "content" => [
            { "type" => "text", "text" => JSON.pretty_generate(result) }
          ],
          "structuredContent" => result,
          "isError" => false
        })
      else
        error_response(req_id, -32601, "Method not found: #{method_name}")
      end
    rescue Mcp::Tools::RepoTools::SecurityError => e
      error_response(req_id, -32003, e.message)
    rescue ArgumentError, Errno::ENOENT => e
      error_response(req_id, -32602, e.message)
    rescue StandardError => e
      error_response(req_id, -32000, e.message)
    end

    private

    def invoke_tool(tool_name, args)
      case tool_name
      when "search_repo"
        @repo_tools.search_repo(query: args["query"], glob: args["glob"])
      when "read_file"
        @repo_tools.read_file(path: args["path"], start_line: args["start_line"] || 1, end_line: args["end_line"])
      when "recent_commits"
        @repo_tools.recent_commits(limit: args["limit"] || 10, path: args["path"])
      when "slice_logs"
        @incident_tools.slice_logs(pattern: args["pattern"], context_lines: args["context_lines"] || 2)
      when "search_runbooks"
        @incident_tools.search_runbooks(query: args["query"])
      else
        raise ArgumentError, "Unknown tool: #{tool_name}"
      end
    end

    def success(id, result)
      { "jsonrpc" => "2.0", "id" => id, "result" => result }
    end

    def error_response(id, code, message)
      { "jsonrpc" => "2.0", "id" => id, "error" => { "code" => code, "message" => message } }
    end
  end
end
