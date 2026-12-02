module Retention
  class PruneJob < ApplicationJob
    queue_as :default

    def perform
      Workspace.where(demo: false).find_each do |workspace|
        cutoff = workspace.retention_days.days.ago
        expired_runs = InvestigationRun
          .joins(:incident)
          .where(incidents: { workspace_id: workspace.id })
          .where("investigation_runs.created_at < ?", cutoff)

        pruned = expired_runs.count
        next if pruned.zero?

        expired_runs.find_each(&:destroy!)
        AuditEvent.record!(
          workspace: workspace,
          actor_type: "Retention::PruneJob",
          action: "retention.runs_pruned",
          metadata: { pruned_runs: pruned, retention_days: workspace.retention_days }
        )
      end
    end
  end
end
