module Ai
  class Client
    ToolUse = Data.define(:id, :name, :input)
    Usage = Data.define(:input_tokens, :output_tokens)
    Response = Data.define(:text, :tool_calls, :usage, :stop_reason, :provider, :model)

    def self.live_configured?
      ENV["ANTHROPIC_API_KEY"].present? || ENV["OPENROUTER_API_KEY"].present?
    end

    def self.for_run(investigation_run)
      return Ai::ReplayClient.new(investigation_run) if investigation_run.replay? || !live_configured?

      anthropic = if ENV["ANTHROPIC_API_KEY"].present?
        Ai::AnthropicClient.new(
          api_key: ENV.fetch("ANTHROPIC_API_KEY"),
          model: investigation_run.model.presence || default_model
        )
      end

      openrouter = if ENV["OPENROUTER_API_KEY"].present?
        Ai::OpenRouterClient.new(
          api_key: ENV.fetch("OPENROUTER_API_KEY"),
          model: ENV["OPENROUTER_MODEL"].presence
        )
      end

      if anthropic && openrouter
        Ai::FallbackClient.new(primary: anthropic, fallback: openrouter)
      else
        anthropic || openrouter
      end
    end

    def self.default_model
      ENV.fetch("FAULTLINE_LLM_MODEL", "claude-sonnet-4-20250514")
    end

    def self.estimate_cost_cents(input_tokens:, output_tokens:)
      # Sonnet-class pricing estimate: ~$3 / 1M input, ~$15 / 1M output
      input_cents = (input_tokens.to_f / 1_000_000.0) * 300.0
      output_cents = (output_tokens.to_f / 1_000_000.0) * 1500.0
      (input_cents + output_cents).round
    end

    def complete(system:, messages:, tools: [], force_final_json: false)
      raise NotImplementedError
    end
  end

  ToolUse = Client::ToolUse
  Usage = Client::Usage
  Response = Client::Response
end
