require "json"

module Mcp
  class KnowledgeServer
    PROTOCOL_VERSION = "2025-03-26".freeze
    SERVER_NAME = "faultline".freeze
    SERVER_VERSION = "1.0.0".freeze

    TOOL_DEFINITIONS = [
      {
        "name" => "list_runbooks",
        "description" => "List approved runbooks in this Faultline workspace (slugs, titles, tags, updated timestamps).",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "tag" => { "type" => "string", "description" => "Optional tag filter" },
            "limit" => { "type" => "integer", "description" => "Maximum number of runbooks to return (default 20, max 50)" }
          }
        }
      },
      {
        "name" => "search_runbooks",
        "description" => "Full-text search across approved runbooks in this workspace.",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "query" => { "type" => "string", "description" => "Search query" },
            "tag" => { "type" => "string", "description" => "Optional tag filter" }
          },
          "required" => [ "query" ]
        }
      },
      {
        "name" => "get_runbook",
        "description" => "Fetch the full approved Markdown runbook, verification checks, and source incident metadata by slug.",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "slug" => { "type" => "string", "description" => "Runbook slug" }
          },
          "required" => [ "slug" ]
        }
      },
      {
        "name" => "search_incidents",
        "description" => "Search resolved incidents in this workspace and link to their approved runbooks.",
        "inputSchema" => {
          "type" => "object",
          "properties" => {
            "query" => { "type" => "string", "description" => "Search query" },
            "severity" => { "type" => "string", "description" => "Optional severity filter (sev1, sev2, sev3, sev4)" }
          },
          "required" => [ "query" ]
        }
      }
    ].freeze

    def initialize(workspace:, token:)
      @workspace = workspace
      @token = token
    end

    def handle(payload)
      return error_response(nil, -32600, "Invalid JSON-RPC request") unless payload.is_a?(Hash) && payload["jsonrpc"] == "2.0"

      req_id = payload["id"]
      method_name = payload["method"].to_s
      params = payload["params"] || {}

      case method_name
      when "initialize"
        success(req_id, {
          "protocolVersion" => PROTOCOL_VERSION,
          "capabilities" => { "tools" => {} },
          "serverInfo" => { "name" => SERVER_NAME, "version" => SERVER_VERSION }
        })
      when "notifications/initialized"
        nil
      when "ping"
        success(req_id, {})
      when "tools/list"
        success(req_id, { "tools" => TOOL_DEFINITIONS })
      when "tools/call"
        handle_tool_call(req_id, params)
      else
        error_response(req_id, -32601, "Method not found: #{method_name}")
      end
    end

    private

    def handle_tool_call(req_id, params)
      tool_name = params["name"].to_s
      args = params["arguments"].is_a?(Hash) ? params["arguments"] : {}

      result = case tool_name
      when "list_runbooks"
        list_runbooks(args)
      when "search_runbooks"
        search_runbooks(args)
      when "get_runbook"
        get_runbook(args)
      when "search_incidents"
        search_incidents(args)
      else
        return error_response(req_id, -32602, "Unknown tool: #{tool_name}")
      end

      @token.touch_last_used!
      AuditEvent.record!(
        workspace: @workspace,
        actor: @token,
        action: "mcp.tool_called",
        resource: @token,
        metadata: { tool: tool_name, arguments: args }
      )

      success(req_id, {
        "content" => [
          { "type" => "text", "text" => JSON.pretty_generate(result) }
        ],
        "structuredContent" => result,
        "isError" => false
      })
    rescue ActiveRecord::RecordNotFound => e
      error_response(req_id, -32004, e.message)
    rescue ArgumentError => e
      error_response(req_id, -32602, e.message)
    end

    def list_runbooks(args)
      limit = [ [ (args["limit"] || 20).to_i, 1 ].max, 50 ].min
      scope = @workspace.runbooks.approved.recent
      scope = scope.with_tag(args["tag"]) if args["tag"].present?

      {
        "runbooks" => scope.limit(limit).map do |rb|
          {
            "slug" => rb.slug,
            "title" => rb.title,
            "tags" => rb.tags,
            "approved_at" => rb.approved_at&.utc&.iso8601,
            "updated_at" => rb.updated_at.utc.iso8601
          }
        end
      }
    end

    def search_runbooks(args)
      query = args["query"].to_s.strip
      raise ArgumentError, "query is required" if query.empty?

      scope = @workspace.runbooks.approved.includes(:current_revision)
      scope = scope.with_tag(args["tag"]) if args["tag"].present?
      scope = scope.search_full_text(query)

      {
        "query" => query,
        "runbooks" => scope.limit(15).map do |rb|
          {
            "slug" => rb.slug,
            "title" => rb.title,
            "tags" => rb.tags,
            "summary" => rb.current_revision&.summary,
            "approved_at" => rb.approved_at&.utc&.iso8601
          }
        end
      }
    end

    def get_runbook(args)
      slug = args["slug"].to_s.strip
      raise ArgumentError, "slug is required" if slug.empty?

      rb = @workspace.runbooks.approved.includes(:current_revision, :source_incident).find_by!(slug: slug)
      rev = rb.current_revision

      {
        "slug" => rb.slug,
        "title" => rb.title,
        "tags" => rb.tags,
        "version_number" => rev&.version_number,
        "approved_at" => rb.approved_at&.utc&.iso8601,
        "markdown" => rb.to_markdown,
        "verification_checks" => rev&.verification_checks || [],
        "source_incident" => rb.source_incident ? {
          "id" => rb.source_incident.id,
          "title" => rb.source_incident.title,
          "severity" => rb.source_incident.severity,
          "status" => rb.source_incident.status
        } : nil
      }
    end

    def search_incidents(args)
      query = args["query"].to_s.strip
      raise ArgumentError, "query is required" if query.empty?

      scope = @workspace.incidents.resolved.includes(:runbooks)
      scope = scope.where(severity: args["severity"]) if args["severity"].present?
      scope = scope.search_full_text(query)

      {
        "query" => query,
        "incidents" => scope.limit(15).map do |inc|
          approved_rbs = inc.runbooks.select(&:approved?)
          {
            "id" => inc.id,
            "title" => inc.title,
            "severity" => inc.severity,
            "status" => inc.status,
            "created_at" => inc.created_at.utc.iso8601,
            "approved_runbooks" => approved_rbs.map { |rb| { "slug" => rb.slug, "title" => rb.title } }
          }
        end
      }
    end

    def success(id, result)
      { "jsonrpc" => "2.0", "id" => id, "result" => result }
    end

    def error_response(id, code, message)
      { "jsonrpc" => "2.0", "id" => id, "error" => { "code" => code, "message" => message } }
    end
  end
end
