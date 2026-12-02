require "json"

module Investigations
  class RunJob < ApplicationJob
    queue_as :default

    WALL_CLOCK_LIMIT_SECONDS = 90

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You are Faultline, a bounded read-only incident investigation agent.
      Your job is to investigate an operational incident using ONLY the provided read-only MCP tools, identify the root cause with concrete evidence, and produce a structured JSON runbook draft.

      Rules:
      - Inspect logs, repository files, recent git commits, and prior approved runbooks before concluding.
      - Never fabricate file paths, line numbers, commit SHAs, or quotes. Every citation MUST quote verbatim text observed in tool outputs or the raw incident input.
      - For repo_file citations, quote exact file lines without line numbers or diff prefixes (+ / -). For git_commit citations, quote the exact commit subject or exact diff line returned by recent_commits.
      - When you have gathered sufficient evidence, respond with ONLY a valid JSON object matching this exact schema (no markdown fences):
      {
        "title": "string",
        "summary": "string",
        "timeline": [
          { "timestamp": "string", "event": "string", "citations": [{ "source_type": "repo_file|git_commit|incident_log|runbook", "locator": "string", "quote": "string" }] }
        ],
        "root_cause_hypotheses": [
          { "hypothesis": "string", "confidence": "high|medium|low", "reasoning": "string", "citations": [{ "source_type": "repo_file|git_commit|incident_log|runbook", "locator": "string", "quote": "string" }] }
        ],
        "runbook_steps": [
          { "title": "string", "instruction": "string", "citations": [{ "source_type": "repo_file|git_commit|incident_log|runbook", "locator": "string", "quote": "string" }] }
        ],
        "verification_checks": [
          { "check": "string", "expected_outcome": "string", "citations": [{ "source_type": "repo_file|git_commit|incident_log|runbook", "locator": "string", "quote": "string" }] }
        ]
      }
      Locator conventions:
      - repo_file: "relative/path.rb:start-end" (e.g. "app/services/webhook_handler.rb:12-28")
      - git_commit: commit SHA (>= 7 chars)
      - incident_log: "incident_log"
      - runbook: runbook slug
    PROMPT

    def perform(investigation_run_id, ai_client: nil)
      run = InvestigationRun.includes(incident: [ :workspace, :repository_source ]).find(investigation_run_id)
      incident = run.incident
      started_monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      return if run.cancelled?

      if run.live? && incident.workspace.budget_exceeded?
        AuditEvent.record!(
          workspace: incident.workspace,
          actor_type: "InvestigationRun",
          actor_id: run.id.to_s,
          action: "workspace.budget_exceeded",
          resource: run,
          metadata: {
            monthly_budget_cents: incident.workspace.monthly_budget_cents,
            current_month_spend_cents: incident.workspace.current_month_spend_cents
          }
        )
        run.update!(
          status: "failed",
          error_message: "Monthly workspace LLM budget cap reached. Increase the limit in Settings or run in replay mode.",
          completed_at: Time.current
        )
        broadcast_run_header(run)
        return
      end

      run.update!(status: "running", started_at: Time.current, error_message: nil)
      incident.update!(status: "investigating") unless incident.resolved?
      AuditEvent.record!(
        workspace: incident.workspace,
        actor_type: "InvestigationRun",
        actor_id: run.id.to_s,
        action: "investigation.started",
        resource: run,
        metadata: { incident_id: incident.id, mode: run.mode }
      )
      broadcast_run_header(run)

      # Ensure repository checkout is synced if attached
      if incident.repository_source.present? && !incident.repository_source.checkout_path.directory?
        incident.repository_source.sync!
      end

      mcp_client = Mcp::Client.new(run)
      tools = mcp_client.discover_tools
      client = ai_client || Ai::Client.for_run(run)

      messages = [
        {
          "role" => "user",
          "content" => build_initial_user_prompt(incident)
        }
      ]

      total_prompt_tokens = 0
      total_completion_tokens = 0
      step_number = 0
      final_text = nil
      provider_name = run.provider
      model_name = run.model

      loop do
        run.reload
        if run.cancelled?
          finish_cancelled!(run, started_monotonic)
          return
        end

        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_monotonic
        force_final = (step_number >= run.max_steps - 1) || (elapsed >= WALL_CLOCK_LIMIT_SECONDS - 10)

        if force_final && step_number > 0
          messages << {
            "role" => "user",
            "content" => "You have reached the investigation step limit. Respond NOW with ONLY the final structured JSON draft object citing the evidence you collected."
          }
        end

        response = client.complete(
          system: SYSTEM_PROMPT,
          messages: messages,
          tools: tools,
          force_final_json: force_final
        )

        provider_name = response.provider
        model_name = response.model
        total_prompt_tokens += response.usage.input_tokens
        total_completion_tokens += response.usage.output_tokens

        if response.tool_calls.any? && !force_final
          assistant_blocks = []
          assistant_blocks << { "type" => "text", "text" => response.text } if response.text.present?
          response.tool_calls.each do |tc|
            assistant_blocks << { "type" => "tool_use", "id" => tc.id, "name" => tc.name, "input" => tc.input }
          end
          messages << { "role" => "assistant", "content" => assistant_blocks }

          tool_result_blocks = []
          response.tool_calls.each do |tc|
            step_number += 1
            result = mcp_client.call_tool(name: tc.name, arguments: tc.input)

            tool_call_record = run.tool_calls.create!(
              step_number: step_number,
              mcp_server_name: result.server_name,
              tool_name: result.tool_name,
              arguments: tc.input || {},
              result_payload: result.payload,
              result_excerpt: result.excerpt,
              status: result.status,
              duration_ms: result.duration_ms
            )

            if result.status == "denied"
              AuditEvent.record!(
                workspace: incident.workspace,
                actor_type: "InvestigationRun",
                actor_id: run.id.to_s,
                action: "tool.denied",
                resource: tool_call_record,
                metadata: { tool_name: tc.name, reason: result.error_message }
              )
            end

            run.update!(
              step_count: step_number,
              provider: provider_name,
              model: model_name,
              prompt_tokens: total_prompt_tokens,
              completion_tokens: total_completion_tokens,
              estimated_cost_cents: Ai::Client.estimate_cost_cents(
                input_tokens: total_prompt_tokens,
                output_tokens: total_completion_tokens
              )
            )
            broadcast_tool_call(run, tool_call_record)
            broadcast_run_header(run)

            tool_result_blocks << {
              "type" => "tool_result",
              "tool_use_id" => tc.id,
              "content" => JSON.generate(result.payload),
              "is_error" => result.status != "ok"
            }

            break if step_number >= run.max_steps
          end

          messages << { "role" => "user", "content" => tool_result_blocks }
        else
          final_text = response.text
          break
        end
      end

      run.reload
      if run.cancelled?
        finish_cancelled!(run, started_monotonic)
        return
      end

      draft_payload = parse_draft_json(final_text, incident)

      run.update!(status: "verifying")
      broadcast_run_header(run)

      verification_summary = Investigations::CitationVerifier.new(run).call(draft_payload)
      duration_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_monotonic) * 1000).round

      run.update!(
        status: "completed",
        provider: provider_name,
        model: model_name,
        step_count: step_number,
        prompt_tokens: total_prompt_tokens,
        completion_tokens: total_completion_tokens,
        estimated_cost_cents: Ai::Client.estimate_cost_cents(
          input_tokens: total_prompt_tokens,
          output_tokens: total_completion_tokens
        ),
        duration_ms: duration_ms,
        draft_payload: draft_payload,
        verification_summary: verification_summary,
        completed_at: Time.current
      )

      incident.update!(status: "draft_ready") unless incident.resolved?
      AuditEvent.record!(
        workspace: incident.workspace,
        actor_type: "InvestigationRun",
        actor_id: run.id.to_s,
        action: "investigation.completed",
        resource: run,
        metadata: {
          step_count: step_number,
          verification_summary: verification_summary,
          duration_ms: duration_ms
        }
      )

      broadcast_run_header(run)
      broadcast_draft_pane(run)

      Notifications::Dispatcher.dispatch(
        workspace: incident.workspace,
        event: "investigation.completed",
        payload: {
          "incident_id" => incident.id,
          "run_id" => run.id,
          "title" => incident.title,
          "verified" => verification_summary["verified"],
          "total" => verification_summary["total"]
        }
      )
    rescue StandardError => e
      if defined?(run) && run.present?
        duration_ms = defined?(started_monotonic) ? ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_monotonic) * 1000).round : 0
        run.update!(
          status: "failed",
          error_message: e.message.to_s.truncate(1000),
          duration_ms: duration_ms,
          completed_at: Time.current
        )
        broadcast_run_header(run)
      end
      raise if Rails.env.test? && !ENV["SWALLOW_JOB_ERRORS"]
    end

    private

    def finish_cancelled!(run, started_monotonic)
      duration_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_monotonic) * 1000).round
      run.update!(duration_ms: duration_ms, completed_at: Time.current)
      broadcast_run_header(run)
    end

    def build_initial_user_prompt(incident)
      <<~TEXT
        Investigate the following incident:
        Title: #{incident.title}
        Severity: #{incident.severity.upcase}
        Connected Repository: #{incident.repository_source&.name || "None"}

        Raw Incident Input / Logs:
        #{incident.raw_input}
      TEXT
    end

    def parse_draft_json(text, incident)
      cleaned = text.to_s.strip
      cleaned = cleaned.sub(/\A```(?:json)?\s*/i, "").sub(/\s*```\z/, "")

      # Extract outermost JSON object if wrapped in prose
      if !cleaned.start_with?("{") && (start_idx = cleaned.index("{")) && (end_idx = cleaned.rindex("}"))
        cleaned = cleaned[start_idx..end_idx]
      end

      parsed = JSON.parse(cleaned)
      {
        "title" => parsed["title"].presence || "Runbook: #{incident.title}",
        "summary" => parsed["summary"].to_s,
        "timeline" => Array(parsed["timeline"]),
        "root_cause_hypotheses" => Array(parsed["root_cause_hypotheses"]),
        "runbook_steps" => Array(parsed["runbook_steps"]),
        "verification_checks" => Array(parsed["verification_checks"])
      }
    rescue JSON::ParserError
      {
        "title" => "Runbook: #{incident.title}",
        "summary" => text.to_s.truncate(1500),
        "timeline" => [],
        "root_cause_hypotheses" => [],
        "runbook_steps" => [],
        "verification_checks" => []
      }
    end

    def broadcast_run_header(run)
      Turbo::StreamsChannel.broadcast_replace_to(
        run.stream_name,
        target: "investigation_run_header_#{run.id}",
        partial: "investigations/run_header",
        locals: { run: run }
      )
    rescue StandardError
      nil
    end

    def broadcast_tool_call(run, tool_call)
      Turbo::StreamsChannel.broadcast_append_to(
        run.stream_name,
        target: "investigation_tool_calls_#{run.id}",
        partial: "investigations/tool_call",
        locals: { tool_call: tool_call }
      )
    rescue StandardError
      nil
    end

    def broadcast_draft_pane(run)
      Turbo::StreamsChannel.broadcast_replace_to(
        run.stream_name,
        target: "investigation_draft_pane_#{run.id}",
        partial: "investigations/draft_pane",
        locals: { run: run, incident: run.incident }
      )
    rescue StandardError
      nil
    end
  end
end
