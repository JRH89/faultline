require "test_helper"

module Ai
  class FallbackClientTest < ActiveSupport::TestCase
    class StubClient
      attr_reader :calls

      def initialize(result: nil, error: nil)
        @result = result
        @error = error
        @calls = 0
      end

      def complete(**)
        @calls += 1
        raise @error if @error

        @result
      end
    end

    test "uses OpenRouter when Anthropic reports exhausted credits" do
      anthropic = StubClient.new(error: ProviderError.new("credits exhausted", credit_exhausted: true))
      openrouter_response = Response.new(text: "ok", tool_calls: [], usage: Usage.new(input_tokens: 1, output_tokens: 1), stop_reason: "end_turn", provider: "openrouter", model: "test-model")
      openrouter = StubClient.new(result: openrouter_response)
      client = FallbackClient.new(primary: anthropic, fallback: openrouter)

      assert_same openrouter_response, client.complete(system: "", messages: [])
      assert_equal 1, anthropic.calls
      assert_equal 1, openrouter.calls
    end

    test "does not use OpenRouter for other Anthropic errors" do
      anthropic = StubClient.new(error: ProviderError.new("bad request", credit_exhausted: false))
      openrouter = StubClient.new
      client = FallbackClient.new(primary: anthropic, fallback: openrouter)

      assert_raises(ProviderError) { client.complete(system: "", messages: []) }
      assert_equal 0, openrouter.calls
    end
  end
end
