require "test_helper"

module Investigations
  class CitationVerifierTest < ActiveSupport::TestCase
    setup do
      @user = User.create!(name: "Verifier Tester", email_address: "verifier-#{SecureRandom.hex(4)}@test.dev", password: "password123")
      @workspace = Workspace.create!(name: "Verifier WS", owner: @user)
      @incident = @workspace.incidents.create!(
        title: "Webhook retry bug",
        severity: "sev1",
        raw_input: "2026-12-01T10:14:06Z ERROR DUPLICATE_CHARGE detected for order_id=ord_7712"
      )
      @run = @incident.investigation_runs.create!(status: "running", mode: "replay")

      @read_tc = @run.tool_calls.create!(
        step_number: 1,
        mcp_server_name: "faultline_internal",
        tool_name: "read_file",
        arguments: { "path" => "app/services/webhook_handler.rb", "start_line" => 1, "end_line" => 20 },
        result_payload: {
          "path" => "app/services/webhook_handler.rb",
          "start_line" => 1,
          "end_line" => 20,
          "content" => "   1 | class WebhookHandler\n   2 |   def call(payload)\n   3 |     @ledger.capture_charge!(payload)\n   4 |   end\n   5 | end"
        },
        status: "ok"
      )

      @commit_tc = @run.tool_calls.create!(
        step_number: 2,
        mcp_server_name: "faultline_internal",
        tool_name: "recent_commits",
        arguments: { "limit" => 5 },
        result_payload: {
          "commits" => [
            {
              "sha" => "abc1234567890abcdef1234567890abcdef12345",
              "short_sha" => "abc12345",
              "subject" => "refactor: remove idempotency check",
              "diff_excerpt" => "- return :duplicate if store.processed?(id)"
            }
          ]
        },
        status: "ok"
      )

      @runbook_tc = @run.tool_calls.create!(
        step_number: 3,
        mcp_server_name: "faultline_internal",
        tool_name: "search_runbooks",
        arguments: { "query" => "webhook" },
        result_payload: {
          "runbooks" => [
            {
              "slug" => "webhook-dedup-runbook",
              "title" => "Webhook Deduplication Runbook",
              "summary" => "Restore ProcessedEventStore idempotency checks immediately."
            }
          ]
        },
        status: "ok"
      )
    end

    test "verifies valid citations across all four source types" do
      draft = {
        "timeline" => [
          {
            "timestamp" => "10:14:06Z",
            "event" => "Duplicate charge logged",
            "citations" => [
              { "source_type" => "incident_log", "locator" => "incident_log", "quote" => "DUPLICATE_CHARGE detected for order_id=ord_7712" }
            ]
          }
        ],
        "root_cause_hypotheses" => [
          {
            "hypothesis" => "Idempotency removed",
            "confidence" => "high",
            "citations" => [
              { "source_type" => "repo_file", "locator" => "app/services/webhook_handler.rb:1-5", "quote" => "@ledger.capture_charge!(payload)" },
              { "source_type" => "git_commit", "locator" => "abc12345", "quote" => "refactor: remove idempotency check" }
            ]
          }
        ],
        "runbook_steps" => [
          {
            "title" => "Follow prior runbook",
            "instruction" => "Restore checks",
            "citations" => [
              { "source_type" => "runbook", "locator" => "webhook-dedup-runbook", "quote" => "Restore ProcessedEventStore idempotency checks" }
            ]
          }
        ],
        "verification_checks" => []
      }

      summary = CitationVerifier.new(@run).call(draft)
      assert_equal 4, summary["total"]
      assert_equal 4, summary["verified"]
      assert_equal 0, summary["unverified"]
      assert_equal 4, @run.citations.verified.count
    end

    test "marks unverified citations with concrete reasons for all four source types" do
      draft = {
        "timeline" => [
          {
            "timestamp" => "10:14:06Z",
            "event" => "Hallucinated log",
            "citations" => [
              { "source_type" => "incident_log", "locator" => "incident_log", "quote" => "THIS LINE NEVER EXISTED IN LOGS" }
            ]
          }
        ],
        "root_cause_hypotheses" => [
          {
            "hypothesis" => "Bad line range and wrong quote",
            "citations" => [
              { "source_type" => "repo_file", "locator" => "app/services/webhook_handler.rb:50-80", "quote" => "@ledger.capture_charge!(payload)" },
              { "source_type" => "repo_file", "locator" => "app/services/webhook_handler.rb:1-5", "quote" => "fabricated_method_call()" },
              { "source_type" => "git_commit", "locator" => "abc12", "quote" => "refactor: remove idempotency check" },
              { "source_type" => "git_commit", "locator" => "deadbeef0000", "quote" => "nonexistent commit" }
            ]
          }
        ],
        "runbook_steps" => [
          {
            "title" => "Bad runbook quote",
            "citations" => [
              { "source_type" => "runbook", "locator" => "webhook-dedup-runbook", "quote" => "totally made up runbook text" },
              { "source_type" => "runbook", "locator" => "missing-runbook", "quote" => "anything" }
            ]
          }
        ],
        "verification_checks" => []
      }

      summary = CitationVerifier.new(@run).call(draft)
      assert_equal 7, summary["total"]
      assert_equal 0, summary["verified"]
      assert_equal 7, summary["unverified"]

      @run.citations.each do |cit|
        assert_equal "unverified", cit.verification_status
        assert cit.verification_note.present?, "Expected concrete verification_note for #{cit.source_type}"
      end
    end

    test "rejects a quote that is in the read but outside the cited line range" do
      draft = {
        "root_cause_hypotheses" => [
          {
            "hypothesis" => "Charge captured without dedup",
            "confidence" => "high",
            "citations" => [
              { "source_type" => "repo_file", "locator" => "app/services/webhook_handler.rb:1-2", "quote" => "@ledger.capture_charge!(payload)" },
              { "source_type" => "repo_file", "locator" => "app/services/webhook_handler.rb:3", "quote" => "@ledger.capture_charge!(payload)" }
            ]
          }
        ]
      }

      summary = CitationVerifier.new(@run).call(draft)
      assert_equal({ "total" => 2, "verified" => 1, "unverified" => 1 }, summary)
      outside = @run.citations.find_by(locator: "app/services/webhook_handler.rb:1-2")
      assert_equal "unverified", outside.verification_status
    end

    test "keeps citations with an unknown source_type unverified" do
      draft = {
        "timeline" => [
          {
            "event" => "Duplicate charge logged",
            "citations" => [
              { "source_type" => "slack_thread", "locator" => "#incidents", "quote" => "DUPLICATE_CHARGE detected for order_id=ord_7712" }
            ]
          }
        ]
      }

      summary = CitationVerifier.new(@run).call(draft)
      assert_equal 0, summary["verified"]
      citation = @run.citations.sole
      assert_equal "unverified", citation.verification_status
      assert_match "Unsupported citation source_type: slack_thread", citation.verification_note
    end
  end
end
