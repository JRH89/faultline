require "test_helper"

module Investigations
  class RunJobTest < ActiveSupport::TestCase
    class FakeAiClient < Ai::Client
      def initialize(responses)
        @responses = responses
        @idx = 0
      end

      def complete(system:, messages:, tools: [], force_final_json: false)
        resp = @responses[@idx] || @responses.last
        @idx += 1
        resp
      end
    end

    setup do
      @user = User.create!(name: "Job Tester", email_address: "job-#{SecureRandom.hex(4)}@test.dev", password: "password123")
      @workspace = Workspace.create!(name: "Job WS", owner: @user)
      @incident = @workspace.incidents.create!(
        title: "Database timeout spike",
        severity: "sev1",
        raw_input: "2026-12-01T10:00:00Z ERROR ConnectionTimeoutError pool exhausted"
      )
    end

    test "completes live-mocked run, denies disallowed tool calls with audit log, and verifies citations" do
      run = @incident.investigation_runs.create!(status: "queued", mode: "live", max_steps: 5)

      fake_client = FakeAiClient.new([
        Ai::Client::Response.new(
          text: "Trying disallowed shell tool and valid slice_logs",
          tool_calls: [
            Ai::Client::ToolUse.new(id: "t1", name: "execute_shell_command", input: { "cmd" => "rm -rf /" }),
            Ai::Client::ToolUse.new(id: "t2", name: "slice_logs", input: { "pattern" => "ConnectionTimeoutError" })
          ],
          usage: Ai::Client::Usage.new(input_tokens: 500, output_tokens: 100),
          stop_reason: "tool_use",
          provider: "anthropic",
          model: "claude-sonnet-test"
        ),
        Ai::Client::Response.new(
          text: JSON.generate({
            title: "Runbook: Database Timeout Spike",
            summary: "Pool exhausted under load.",
            timeline: [
              {
                timestamp: "10:00:00Z",
                event: "ConnectionTimeoutError occurred",
                citations: [
                  { source_type: "incident_log", locator: "incident_log", quote: "ERROR ConnectionTimeoutError pool exhausted" }
                ]
              }
            ],
            root_cause_hypotheses: [],
            runbook_steps: [],
            verification_checks: []
          }),
          tool_calls: [],
          usage: Ai::Client::Usage.new(input_tokens: 700, output_tokens: 200),
          stop_reason: "end_turn",
          provider: "anthropic",
          model: "claude-sonnet-test"
        )
      ])

      Investigations::RunJob.perform_now(run.id, ai_client: fake_client)
      run.reload

      assert_equal "completed", run.status
      assert_equal "draft_ready", @incident.reload.status
      assert_equal 2, run.tool_calls.count
      assert_equal "denied", run.tool_calls.first.status
      assert_equal "ok", run.tool_calls.second.status
      assert @workspace.audit_events.where(action: "tool.denied").exists?
      assert_equal 1, run.verification_summary["verified"]
      assert_equal 0, run.verification_summary["unverified"]
    end

    test "respects max_steps cap" do
      run = @incident.investigation_runs.create!(status: "queued", mode: "live", max_steps: 2)

      looping_client = FakeAiClient.new([
        Ai::Client::Response.new(
          text: "Step 1",
          tool_calls: [ Ai::Client::ToolUse.new(id: "t1", name: "slice_logs", input: { "pattern" => "ERROR" }) ],
          usage: Ai::Client::Usage.new(input_tokens: 200, output_tokens: 50),
          stop_reason: "tool_use",
          provider: "anthropic",
          model: "claude-sonnet-test"
        ),
        Ai::Client::Response.new(
          text: JSON.generate({ title: "Capped Draft", summary: "Reached cap", timeline: [], root_cause_hypotheses: [], runbook_steps: [], verification_checks: [] }),
          tool_calls: [],
          usage: Ai::Client::Usage.new(input_tokens: 300, output_tokens: 80),
          stop_reason: "end_turn",
          provider: "anthropic",
          model: "claude-sonnet-test"
        )
      ])

      Investigations::RunJob.perform_now(run.id, ai_client: looping_client)
      run.reload
      assert_equal "completed", run.status
      assert run.step_count <= 2
    end

    test "respects cancellation before execution" do
      run = @incident.investigation_runs.create!(status: "cancelled", mode: "replay")
      Investigations::RunJob.perform_now(run.id)
      assert_equal "cancelled", run.reload.status
      assert_equal 0, run.tool_calls.count
    end
  end
end
