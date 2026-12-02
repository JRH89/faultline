class WorkspacesController < ApplicationController
  def create
    workspace = Workspace.new(name: params[:name], owner: current_user)

    ActiveRecord::Base.transaction do
      workspace.save!
      WorkspaceMembership.create!(workspace: workspace, user: current_user, role: "owner")
      AuditEvent.record!(
        workspace: workspace,
        actor: current_user,
        action: "workspace.created",
        resource: workspace,
        metadata: { name: workspace.name }
      )
    end

    cookies.signed.permanent[:workspace_id] = { value: workspace.id, httponly: true, same_site: :lax }
    redirect_to dashboard_path, notice: "Workspace '#{workspace.name}' created and active."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to settings_path, alert: e.record.errors.full_messages.to_sentence
  end

  def update
    budget_dollars = params[:monthly_budget_dollars].to_s.strip
    budget_cents = budget_dollars.present? ? (budget_dollars.to_f * 100).round : nil

    if current_workspace.update(
      name: params[:name].presence || current_workspace.name,
      monthly_budget_cents: budget_cents,
      retention_days: params[:retention_days].presence || current_workspace.retention_days
    )
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "workspace.governance_updated",
        resource: current_workspace,
        metadata: {
          monthly_budget_cents: current_workspace.monthly_budget_cents,
          retention_days: current_workspace.retention_days
        }
      )
      redirect_to settings_path, notice: "Workspace governance settings saved."
    else
      redirect_to settings_path, alert: current_workspace.errors.full_messages.to_sentence
    end
  end
end
