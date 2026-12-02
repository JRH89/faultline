require "test_helper"

module Ai
  class OpenRouterAndFallbackTest < ActiveSupport::TestCase
    class FailingClient < Ai::Client
      def complete(system:, messages:, tools: [], force_final_json: false)
        raise ProviderError.new("Your credit balance is too low", credit_exhausted: true)
      end
    end

    class StubClient < Ai::Client
      def initialize(provider:)
        @provider = provider
      end

      def complete(system:, messages:, tools: [], force_final_json: false)
        Response.new(
          text: '{"title":"Recovered"}',
          tool_calls: [],
          usage: Usage.new(input_tokens: 100, output_tokens: 50),
          stop_reason: "stop",
          provider: @provider,
          model: "anthropic/claude-sonnet-4"
        )
      end
    end

    test "FallbackClient falls back to secondary provider when primary credits are exhausted" do
      fallback = Ai::FallbackClient.new(primary: FailingClient.new, fallback: StubClient.new(provider: "openrouter"))
      resp = fallback.complete(system: "sys", messages: [ { "role" => "user", "content" => "hi" } ])

      assert_equal "openrouter", resp.provider
      assert_equal '{"title":"Recovered"}', resp.text
    end

    test "OpenRouterClient translates tool_use and tool_result messages and parses response" do
      client = Ai::OpenRouterClient.new(api_key: "sk-or-test", model: "anthropic/claude-sonnet-4")

      translated = client.send(:build_openai_messages, "Be thorough", [
        { "role" => "user", "content" => "Investigate crash" },
        {
          "role" => "assistant",
          "content" => [
            { "type" => "text", "text" => "Checking logs" },
            { "type" => "tool_use", "id" => "call_1", "name" => "slice_logs", "input" => { "pattern" => "ERROR" } }
          ]
        },
        {
          "role" => "user",
          "content" => [
            { "type" => "tool_result", "tool_use_id" => "call_1", "content" => '{"match_count":1}' }
          ]
        }
      ])

      assert_equal "system", translated[0]["role"]
      assert_equal "assistant", translated[2]["role"]
      assert_equal "slice_logs", translated[2]["tool_calls"].first.dig("function", "name")
      assert_equal "tool", translated[3]["role"]
      assert_equal "call_1", translated[3]["tool_call_id"]

      parsed = client.send(:parse_response, {
        "model" => "anthropic/claude-sonnet-4",
        "choices" => [
          {
            "finish_reason" => "tool_calls",
            "message" => {
              "content" => "Reading file",
              "tool_calls" => [
                {
                  "id" => "call_2",
                  "type" => "function",
                  "function" => { "name" => "read_file", "arguments" => '{"path":"app/app.rb"}' }
                }
              ]
            }
          }
        ],
        "usage" => { "prompt_tokens" => 320, "completion_tokens" => 80 }
      })

      assert_equal "openrouter", parsed.provider
      assert_equal 1, parsed.tool_calls.length
      assert_equal "read_file", parsed.tool_calls.first.name
      assert_equal({ "path" => "app/app.rb" }, parsed.tool_calls.first.input)
      assert_equal 320, parsed.usage.input_tokens
      assert_equal 80, parsed.usage.output_tokens
    end

    test "Ai::Client.for_run wires Anthropic -> OpenRouter fallback when both keys are present" do
      user = User.create!(name: "OR Test", email_address: "or-#{SecureRandom.hex(4)}@test.dev", password: "password123")
      ws = Workspace.create!(name: "OR WS", owner: user)
      inc = ws.incidents.create!(title: "Test", severity: "sev2", raw_input: "err")
      run = inc.investigation_runs.create!(status: "queued", mode: "live")

      orig_a = ENV["ANTHROPIC_API_KEY"]
      orig_o = ENV["OPENROUTER_API_KEY"]
      begin
        ENV["ANTHROPIC_API_KEY"] = "sk-ant-test"
        ENV["OPENROUTER_API_KEY"] = "sk-or-test"
        assert_instance_of Ai::FallbackClient, Ai::Client.for_run(run)

        ENV.delete("ANTHROPIC_API_KEY")
        assert_instance_of Ai::OpenRouterClient, Ai::Client.for_run(run)

        ENV.delete("OPENROUTER_API_KEY")
        assert_instance_of Ai::ReplayClient, Ai::Client.for_run(run)
      ensure
        orig_a ? ENV["ANTHROPIC_API_KEY"] = orig_a : ENV.delete("ANTHROPIC_API_KEY")
        orig_o ? ENV["OPENROUTER_API_KEY"] = orig_o : ENV.delete("OPENROUTER_API_KEY")
      end
    end
  end
end
