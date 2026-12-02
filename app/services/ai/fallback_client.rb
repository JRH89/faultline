module Ai
  class FallbackClient < Client
    def initialize(primary:, fallback:)
      @primary = primary
      @fallback = fallback
      @use_fallback = false
    end

    def complete(system:, messages:, tools: [], force_final_json: false)
      if @use_fallback
        return @fallback.complete(system: system, messages: messages, tools: tools, force_final_json: force_final_json)
      end

      @primary.complete(system: system, messages: messages, tools: tools, force_final_json: force_final_json)
    rescue ProviderError => e
      raise unless e.credit_exhausted?

      Rails.logger.warn("[Ai::FallbackClient] Primary provider credits exhausted (#{e.message}); switching to fallback provider")
      @use_fallback = true
      @fallback.complete(system: system, messages: messages, tools: tools, force_final_json: force_final_json)
    end
  end
end
