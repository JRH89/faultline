class AnalyticsController < ApplicationController
  def show
    runs_scope = InvestigationRun.joins(:incident).where(incidents: { workspace_id: current_workspace.id })
    completed_runs = runs_scope.where(status: "completed")

    @total_runs = runs_scope.count
    @completed_runs_count = completed_runs.count
    @total_tokens = runs_scope.sum("prompt_tokens + completion_tokens")
    @total_cost_cents = runs_scope.sum(:estimated_cost_cents)
    @avg_latency_ms = completed_runs.average(:duration_ms)&.round || 0

    rates = completed_runs.filter_map(&:verification_rate)
    @avg_verification_rate = rates.any? ? (rates.sum / rates.length).round(1) : nil

    @provider_breakdown = runs_scope.group(:provider).count
    @tool_usage = ToolCall
      .joins(investigation_run: :incident)
      .where(incidents: { workspace_id: current_workspace.id })
      .group(:tool_name, :status)
      .count
    @denied_tools_count = ToolCall
      .joins(investigation_run: :incident)
      .where(incidents: { workspace_id: current_workspace.id }, status: "denied")
      .count

    @recent_runs = runs_scope.includes(:incident).order(created_at: :desc).limit(12)
    @chain_valid = AuditEvent.verify_chain(current_workspace)
    @monthly_spend_cents = current_workspace.current_month_spend_cents
    @monthly_budget_cents = current_workspace.monthly_budget_cents
    @eval_report = load_latest_eval_report
  end

  private

  def load_latest_eval_report
    path = Rails.root.join("evals", "results", "latest.json")
    return nil unless path.file?

    JSON.parse(File.read(path))
  rescue JSON::ParserError
    nil
  end
end
