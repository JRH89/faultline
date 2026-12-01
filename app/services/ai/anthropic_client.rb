require "json"
require "net/http"

module Ai
  class AnthropicClient < Client
    API_URL = URI("https://api.anthropic.com/v1/messages").freeze
    API_VERSION = "2023-06-01".freeze
    TIMEOUT_SECONDS = 45

    def initialize(api_key:, model: Ai::Client.default_model)
      @api_key = api_key
      @model = model
    end

    def complete(system:, messages:, tools: [], force_final_json: false)
      body = {
        model: @model,
        max_tokens: 4096,
        system: system,
        messages: messages
      }

      if tools.any? && !force_final_json
        body[:tools] = tools.map do |t|
          {
            name: t.name,
            description: t.description,
            input_schema: t.input_schema
          }
        end
      end

      http = Net::HTTP.new(API_URL.host, API_URL.port)
      http.use_ssl = true
      http.open_timeout = 10
      http.read_timeout = TIMEOUT_SECONDS

      request = Net::HTTP::Post.new(API_URL.request_uri)
      request["Content-Type"] = "application/json"
      request["x-api-key"] = @api_key
      request["anthropic-version"] = API_VERSION
      request.body = JSON.generate(body)

      response = http.request(request)
      unless response.is_a?(Net::HTTPSuccess)
        raise "Anthropic API error (HTTP #{response.code}): #{response.body.to_s.truncate(500)}"
      end

      parsed = JSON.parse(response.body)
      content_blocks = Array(parsed["content"])

      text_parts = content_blocks.select { |b| b["type"] == "text" }.map { |b| b["text"] }
      tool_uses = content_blocks.select { |b| b["type"] == "tool_use" }.map do |b|
        ToolUse.new(id: b["id"], name: b["name"], input: b["input"] || {})
      end

      usage_data = parsed["usage"] || {}
      usage = Usage.new(
        input_tokens: usage_data["input_tokens"].to_i,
        output_tokens: usage_data["output_tokens"].to_i
      )

      Response.new(
        text: text_parts.join("\n"),
        tool_calls: tool_uses,
        usage: usage,
        stop_reason: parsed["stop_reason"],
        provider: "anthropic",
        model: @model
      )
    end
  end
end
