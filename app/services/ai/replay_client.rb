require "json"

module Ai
  class ReplayClient < Client
    def initialize(investigation_run)
      @run = investigation_run
      @incident = investigation_run.incident
      @turn = 0
      @trace = load_trace
    end

    def complete(system:, messages:, tools: [], force_final_json: false)
      @turn += 1
      steps = Array(@trace["steps"])

      if !force_final_json && @turn <= steps.length
        step = steps[@turn - 1]
        tool_calls = Array(step["tool_calls"]).map.with_index do |tc, idx|
          ToolUse.new(
            id: "replay_tool_#{@turn}_#{idx + 1}",
            name: tc["name"],
            input: tc["arguments"] || {}
          )
        end

        return Response.new(
          text: step["thought"].to_s,
          tool_calls: tool_calls,
          usage: Usage.new(input_tokens: 680 + (@turn * 210), output_tokens: 140),
          stop_reason: "tool_use",
          provider: "replay",
          model: "faultline-replay-v1"
        )
      end

      final_draft = materialize_draft(@trace["final_draft"], messages)
      Response.new(
        text: JSON.generate(final_draft),
        tool_calls: [],
        usage: Usage.new(input_tokens: 1450, output_tokens: 620),
        stop_reason: "end_turn",
        provider: "replay",
        model: "faultline-replay-v1"
      )
    end

    private

    def load_trace
      fixture_key = @incident.metadata.to_h["replay_fixture"] || infer_fixture_key
      paths = [
        Rails.root.join("demo", "replay_traces", "#{fixture_key}.json"),
        Rails.root.join("evals", "fixtures", fixture_key.to_s, "replay_trace.json")
      ]
      found = paths.find(&:file?)
      return JSON.parse(File.read(found)) if found

      build_generic_trace
    end

    def infer_fixture_key
      text = "#{@incident.title} #{@incident.raw_input}".downcase
      return "duplicate_webhook_charges" if text.include?("webhook") || text.include?("idempotency") || text.include?("duplicate")
      return "pg_pool_exhaustion" if text.include?("connection") || text.include?("pool") || text.include?("timeout")
      return "redis_cache_stampede" if text.include?("redis") || text.include?("stampede") || text.include?("cache")

      "generic"
    end

    def build_generic_trace
      first_log_line = @incident.raw_input.to_s.lines.map(&:strip).find(&:present?) || @incident.title
      {
        "steps" => [
          {
            "thought" => "Searching incident logs and existing approved runbooks for context.",
            "tool_calls" => [
              { "name" => "slice_logs", "arguments" => { "pattern" => first_log_line.split(/\s+/).first(3).join(" "), "context_lines" => 2 } },
              { "name" => "search_runbooks", "arguments" => { "query" => @incident.title.split(/\s+/).first(3).join(" ") } }
            ]
          }
        ],
        "final_draft" => {
          "title" => "Runbook: #{@incident.title}",
          "summary" => "Automated replay investigation summary based on submitted incident logs.",
          "timeline" => [
            {
              "timestamp" => "T+00m",
              "event" => "Incident reported with initial error signature.",
              "citations" => [
                { "source_type" => "incident_log", "locator" => "incident_log", "quote" => first_log_line }
              ]
            }
          ],
          "root_cause_hypotheses" => [
            {
              "hypothesis" => "Observed failure signature requires repository inspection for code-level root cause.",
              "confidence" => "medium",
              "reasoning" => "Log slice confirmed the reported symptom; connect a repository or configure ANTHROPIC_API_KEY for live deep-dive analysis.",
              "citations" => [
                { "source_type" => "incident_log", "locator" => "incident_log", "quote" => first_log_line }
              ]
            }
          ],
          "runbook_steps" => [
            {
              "title" => "Verify alert scope and isolate affected traffic",
              "instruction" => "Confirm error rate and affected endpoints matching the incident log signature before rolling back recent changes.",
              "citations" => [
                { "source_type" => "incident_log", "locator" => "incident_log", "quote" => first_log_line }
              ]
            }
          ],
          "verification_checks" => [
            {
              "check" => "Confirm error signature no longer appears in application logs",
              "expected_outcome" => "Zero occurrences of the incident error line over a 10-minute window.",
              "citations" => [
                { "source_type" => "incident_log", "locator" => "incident_log", "quote" => first_log_line }
              ]
            }
          ]
        }
      }
    end

    # Resolves dynamic placeholders like {{commit_sha:subject_substring}} from actual tool outputs in this run
    def materialize_draft(draft, _messages)
      commits = extract_observed_commits
      deep_resolve(draft, commits)
    end

    def extract_observed_commits
      @run.tool_calls.where(tool_name: "recent_commits", status: "ok").flat_map do |tc|
        Array(tc.result_payload.to_h["commits"])
      end
    end

    def deep_resolve(obj, commits)
      case obj
      when Hash
        obj.transform_values { |v| deep_resolve(v, commits) }
      when Array
        obj.map { |v| deep_resolve(v, commits) }
      when String
        obj.gsub(/\{\{commit_sha:([^}]+)\}\}/) do |match|
          needle = Regexp.last_match(1).downcase
          found = commits.find { |c| c["subject"].to_s.downcase.include?(needle) }
          found ? found["sha"].to_s : match
        end
      else
        obj
      end
    end
  end
end
