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

    incidents_scope = current_workspace.incidents
    @total_incidents = incidents_scope.count
    @resolved_incidents_count = incidents_scope.where(status: "resolved").count
    severity_counts = incidents_scope.group(:severity).count
    @severity_breakdown = Incident::SEVERITIES.index_with { |sev| severity_counts.fetch(sev, 0) }

    first_completed = completed_runs.where.not(completed_at: nil).group(:incident_id).minimum(:completed_at)
    mttd_values = if first_completed.any?
      incidents_scope.where(id: first_completed.keys).pluck(:id, :created_at).filter_map do |inc_id, created_at|
        completed_at = first_completed[inc_id]
        next unless completed_at && created_at

        [ completed_at - created_at, 0.0 ].max
      end
    else
      []
    end
    @avg_mttd_seconds = mttd_values.any? ? (mttd_values.sum / mttd_values.length).round(1) : nil

    mttr_values = incidents_scope.where(status: "resolved").pluck(:created_at, :updated_at).filter_map do |created_at, updated_at|
      next unless created_at && updated_at

      [ (updated_at - created_at) / 60.0, 0.0 ].max
    end
    @avg_mttr_minutes = mttr_values.any? ? (mttr_values.sum / mttr_values.length).round(1) : nil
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
