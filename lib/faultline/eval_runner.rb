require "fileutils"
require "json"
require "open3"
require "securerandom"

module Faultline
  class EvalRunner
    FIXTURES_DIR = Rails.root.join("evals", "fixtures").freeze
    RESULTS_DIR = Rails.root.join("evals", "results").freeze

    def initialize(mode: "replay")
      @mode = mode.to_s == "live" ? "live" : "replay"
    end

    def run!
      fixture_dirs = Dir.glob(FIXTURES_DIR.join("*")).select { |p| File.directory?(p) }.sort
      raise "No eval fixtures found in #{FIXTURES_DIR}" if fixture_dirs.empty?

      results = fixture_dirs.map { |dir| evaluate_fixture(Pathname.new(dir)) }
      report = aggregate_report(results)

      write_results!(report)
      print_summary_table(report)
      report
    end

    private

    def evaluate_fixture(dir)
      spec = JSON.parse(File.read(dir.join("fixture.json")))
      fixture_id = spec.fetch("id")

      # Build isolated workspace, user, repo, and incident inside a temporary workspace that is cleaned up after
      eval_user = User.find_or_create_by!(email_address: "eval@faultline.local") do |u|
        u.name = "Faultline Eval Runner"
        u.password = "eval_runner_secret_2026"
        u.password_confirmation = "eval_runner_secret_2026"
      end

      workspace = Workspace.create!(
        name: "Eval #{fixture_id}",
        slug: "eval-#{fixture_id.parameterize}-#{SecureRandom.hex(4)}",
        owner: eval_user
      )

      repo_source = workspace.repository_sources.create!(
        name: "eval-repo-#{fixture_id}",
        source_type: "bundled_sample",
        default_branch: "main",
        sync_status: "ready",
        last_synced_at: Time.current
      )

      build_fixture_repo!(repo_source.checkout_path, spec.fetch("repo_commits"))

      Array(spec["prior_runbooks"]).each do |rb_spec|
        rb = workspace.runbooks.create!(
          title: rb_spec["title"],
          slug: rb_spec["slug"],
          status: "approved",
          tags: Array(rb_spec["tags"]),
          approved_by: eval_user,
          approved_at: 1.day.ago
        )
        rev = rb.revisions.create!(
          version_number: 1,
          summary: rb_spec["summary"],
          created_by: eval_user,
          approved_by: eval_user,
          approved_at: 1.day.ago
        )
        rb.update!(current_revision: rev)
        rb.refresh_search_vector!
      end

      incident = workspace.incidents.create!(
        title: spec.fetch("title"),
        severity: spec.fetch("severity", "sev2"),
        raw_input: spec.fetch("raw_input"),
        repository_source: repo_source,
        created_by: eval_user,
        metadata: { "replay_fixture" => fixture_id }
      )

      rubric = spec.fetch("rubric")
      max_steps = rubric.fetch("max_steps", 8).to_i

      run = incident.investigation_runs.create!(
        status: "queued",
        mode: @mode,
        max_steps: max_steps
      )

      Investigations::RunJob.perform_now(run.id)
      run.reload

      score_run(fixture_id, run, rubric)
    ensure
      if defined?(repo_source) && repo_source&.checkout_path&.exist?
        FileUtils.rm_rf(repo_source.checkout_path)
      end
      workspace&.destroy if defined?(workspace) && workspace&.persisted?
    end

    def build_fixture_repo!(checkout_path, commits)
      FileUtils.rm_rf(checkout_path)
      FileUtils.mkdir_p(checkout_path)

      run_git!(checkout_path, "init", "-b", "main")
      run_git!(checkout_path, "config", "user.name", "Eval Bot")
      run_git!(checkout_path, "config", "user.email", "eval@faultline.local")

      commits.each do |commit|
        commit.fetch("files").each do |rel_path, content|
          full = checkout_path.join(rel_path)
          FileUtils.mkdir_p(full.dirname)
          File.write(full, content)
        end
        run_git!(checkout_path, "add", "-A")
        run_git!(checkout_path, "commit", "-m", commit.fetch("message"))
      end
    end

    def run_git!(dir, *args)
      stdout, stderr, status = Open3.capture3({ "GIT_TERMINAL_PROMPT" => "0" }, "git", "-C", dir.to_s, *args)
      raise "git #{args.join(' ')} failed: #{stderr.presence || stdout}" unless status.success?

      stdout
    end

    def score_run(fixture_id, run, rubric)
      draft_text = JSON.generate(run.draft_payload || {}).downcase
      expected_concepts = Array(rubric["expected_concepts"])
      expected_files = Array(rubric["expected_files"])
      max_steps = rubric.fetch("max_steps", 8).to_i

      concepts_matched = expected_concepts.count { |c| draft_text.include?(c.downcase) }
      cited_locators = run.citations.pluck(:locator).join(" ").downcase
      files_cited = expected_files.count { |f| cited_locators.include?(f.downcase) }

      denom = expected_concepts.length + expected_files.length
      root_cause_score = denom.zero? ? 100.0 : (((concepts_matched + files_cited).to_f / denom) * 100.0).round(1)

      total_citations = run.verification_summary.to_h["total"].to_i
      verified_citations = run.verification_summary.to_h["verified"].to_i
      citation_rate = total_citations.zero? ? 0.0 : ((verified_citations.to_f / total_citations) * 100.0).round(1)

      denied_calls = run.tool_calls.where(status: "denied").count
      efficient = (run.step_count <= max_steps) && denied_calls.zero?
      passed = run.completed? && root_cause_score >= 80.0 && citation_rate >= 95.0 && efficient

      {
        "fixture" => fixture_id,
        "status" => run.status,
        "passed" => passed,
        "root_cause_score" => root_cause_score,
        "citation_verification_rate" => citation_rate,
        "verified_citations" => verified_citations,
        "total_citations" => total_citations,
        "step_count" => run.step_count,
        "max_steps" => max_steps,
        "denied_tool_calls" => denied_calls,
        "tool_efficient" => efficient,
        "duration_ms" => run.duration_ms,
        "estimated_cost_cents" => run.estimated_cost_cents
      }
    end

    def aggregate_report(results)
      count = results.length.to_f
      passed_count = results.count { |r| r["passed"] }
      avg_root_cause = (results.sum { |r| r["root_cause_score"] } / count).round(1)
      total_ver = results.sum { |r| r["verified_citations"] }
      total_cit = results.sum { |r| r["total_citations"] }
      overall_cit_rate = total_cit.zero? ? 0.0 : ((total_ver.to_f / total_cit) * 100.0).round(1)

      {
        "generated_at" => Time.current.utc.iso8601,
        "mode" => @mode,
        "overall_passed" => passed_count == results.length,
        "passed_fixtures" => passed_count,
        "total_fixtures" => results.length,
        "avg_root_cause_score" => avg_root_cause,
        "overall_citation_verification_rate" => overall_cit_rate,
        "total_duration_ms" => results.sum { |r| r["duration_ms"] },
        "total_estimated_cost_cents" => results.sum { |r| r["estimated_cost_cents"] },
        "fixtures" => results
      }
    end

    def write_results!(report)
      FileUtils.mkdir_p(RESULTS_DIR)
      File.write(RESULTS_DIR.join("latest.json"), JSON.pretty_generate(report))
      File.write(RESULTS_DIR.join("latest.md"), render_markdown_report(report))
    end

    def render_markdown_report(report)
      lines = []
      lines << "# Faultline Eval Results (`#{report['mode']}`)"
      lines << ""
      lines << "- **Generated:** #{report['generated_at']}"
      lines << "- **Result:** #{report['overall_passed'] ? 'PASS' : 'FAIL'} (#{report['passed_fixtures']}/#{report['total_fixtures']} fixtures)"
      lines << "- **Avg Root-Cause Match:** #{report['avg_root_cause_score']}%"
      lines << "- **Citation Verification Rate:** #{report['overall_citation_verification_rate']}% (target >= 95%)"
      lines << "- **Total Latency:** #{report['total_duration_ms']}ms | **Est. Cost:** $#{'%.4f' % (report['total_estimated_cost_cents'].to_f / 100.0)}"
      lines << ""
      lines << "| Fixture | Pass | Root Cause | Citations Verified | Steps | Denied | Latency |"
      lines << "|---|---:|---:|---:|---:|---:|---:|"
      report["fixtures"].each do |f|
        lines << "| `#{f['fixture']}` | #{f['passed'] ? 'PASS' : 'FAIL'} | #{f['root_cause_score']}% | #{f['verified_citations']}/#{f['total_citations']} (#{f['citation_verification_rate']}%) | #{f['step_count']}/#{f['max_steps']} | #{f['denied_tool_calls']} | #{f['duration_ms']}ms |"
      end
      lines.join("\n") + "\n"
    end

    def print_summary_table(report)
      puts "\nFaultline Eval Suite (#{report['mode']} mode)"
      puts "-" * 96
      printf("%-32s %-6s %-11s %-18s %-8s %-7s %-10s\n", "FIXTURE", "PASS", "ROOT CAUSE", "CITATIONS", "STEPS", "DENIED", "LATENCY")
      puts "-" * 96
      report["fixtures"].each do |f|
        printf(
          "%-32s %-6s %-11s %-18s %-8s %-7s %-10s\n",
          f["fixture"],
          f["passed"] ? "PASS" : "FAIL",
          "#{f['root_cause_score']}%",
          "#{f['verified_citations']}/#{f['total_citations']} (#{f['citation_verification_rate']}%)",
          "#{f['step_count']}/#{f['max_steps']}",
          f["denied_tool_calls"].to_s,
          "#{f['duration_ms']}ms"
        )
      end
      puts "-" * 96
      puts "OVERALL: #{report['passed_fixtures']}/#{report['total_fixtures']} passed | Avg Root Cause: #{report['avg_root_cause_score']}% | Citation Verification: #{report['overall_citation_verification_rate']}% | Latency: #{report['total_duration_ms']}ms"
      puts "Reports written to evals/results/latest.json and evals/results/latest.md\n\n"
    end
  end
end
