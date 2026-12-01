class DashboardController < ApplicationController
  def show
    @active_incidents = current_workspace.incidents.active.includes(:repository_source, :investigation_runs).recent.limit(8)
    @recent_runs = InvestigationRun
      .joins(:incident)
      .where(incidents: { workspace_id: current_workspace.id })
      .includes(:incident)
      .order(created_at: :desc)
      .limit(6)
    @approved_runbooks = current_workspace.runbooks.approved.includes(:current_revision).recent.limit(6)
    @stats = {
      active_incidents: current_workspace.incidents.active.count,
      resolved_incidents: current_workspace.incidents.resolved.count,
      approved_runbooks: current_workspace.runbooks.approved.count,
      connected_repos: current_workspace.repository_sources.count
    }
  end
end
