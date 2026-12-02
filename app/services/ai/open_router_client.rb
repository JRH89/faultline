require "json"
require "net/http"

module Ai
  class OpenRouterClient < Client
    API_URL = URI("https://openrouter.ai/api/v1/chat/completions").freeze
    TIMEOUT_SECONDS = 45
    DEFAULT_MODEL = "anthropic/claude-sonnet-5.5".freeze

    def initialize(api_key:, model: nil)
      @api_key = api_key
      @model = model.presence || ENV.fetch("OPENROUTER_MODEL", DEFAULT_MODEL)
    end

    def complete(system:, messages:, tools: [], force_final_json: false)
      body = {
        model: @model,
        max_tokens: 4096,
        messages: build_openai_messages(system, messages)
      }

      if tools.any? && !force_final_json
        body[:tools] = tools.map do |t|
          {
            type: "function",
            function: {
              name: t.name,
              description: t.description,
              parameters: t.input_schema
            }
          }
        end
        body[:tool_choice] = "auto"
      elsif force_final_json
        body[:response_format] = { type: "json_object" }
      end

      http = Net::HTTP.new(API_URL.host, API_URL.port)
      http.use_ssl = true
      http.open_timeout = 10
      http.read_timeout = TIMEOUT_SECONDS

      request = Net::HTTP::Post.new(API_URL.request_uri)
      request["Content-Type"] = "application/json"
      request["Authorization"] = "Bearer #{@api_key}"
      request["HTTP-Referer"] = ENV.fetch("FAULTLINE_PUBLIC_URL", "https://faultline.codefrontlabs.com")
      request["X-Title"] = "Faultline"
      request.body = JSON.generate(body)

      response = http.request(request)
      unless response.is_a?(Net::HTTPSuccess)
        raise "OpenRouter API error (HTTP #{response.code}): #{response.body.to_s.truncate(500)}"
      end

      parse_response(JSON.parse(response.body))
    end

    private

    def build_openai_messages(system, messages)
      result = []
      result << { "role" => "system", "content" => system } if system.present?

      Array(messages).each do |msg|
        role = msg["role"].to_s
        content = msg["content"]

        if content.is_a?(String)
          result << { "role" => role, "content" => content }
        elsif content.is_a?(Array)
          if role == "assistant"
            text_parts = content.select { |b| b["type"] == "text" }.map { |b| b["text"] }.join("\n")
            tool_uses = content.select { |b| b["type"] == "tool_use" }.map do |b|
              {
                "id" => b["id"],
                "type" => "function",
                "function" => {
                  "name" => b["name"],
                  "arguments" => JSON.generate(b["input"] || {})
                }
              }
            end
            entry = { "role" => "assistant", "content" => text_parts.presence }
            entry["tool_calls"] = tool_uses if tool_uses.any?
            result << entry
          else
            # Tool results and/or user text blocks
            content.each do |block|
              if block["type"] == "tool_result"
                result << {
                  "role" => "tool",
                  "tool_call_id" => block["tool_use_id"],
                  "content" => block["content"].to_s
                }
              elsif block["type"] == "text"
                result << { "role" => role, "content" => block["text"].to_s }
              end
            end
          end
        end
      end

      result
    end

    def parse_response(parsed)
      choice = Array(parsed["choices"]).first || {}
      message = choice["message"] || {}
      text = message["content"].to_s

      tool_uses = Array(message["tool_calls"]).map do |tc|
        raw_args = tc.dig("function", "arguments")
        parsed_input = if raw_args.is_a?(Hash)
          raw_args
        else
          begin
            JSON.parse(raw_args.to_s.presence || "{}")
          rescue JSON::ParserError
            {}
          end
        end

        ToolUse.new(
          id: tc["id"].presence || SecureRandom.uuid,
          name: tc.dig("function", "name").to_s,
          input: parsed_input
        )
      end

      usage_data = parsed["usage"] || {}
      usage = Usage.new(
        input_tokens: usage_data["prompt_tokens"].to_i,
        output_tokens: usage_data["completion_tokens"].to_i
      )

      Response.new(
        text: text,
        tool_calls: tool_uses,
        usage: usage,
        stop_reason: choice["finish_reason"],
        provider: "openrouter",
        model: parsed["model"].presence || @model
      )
    end
  end
end
