class IncidentsController < ApplicationController
  before_action :set_incident, only: %i[show investigate cancel_run review approve resolve reopen destroy]

  def index
    @incidents = current_workspace.incidents.includes(:repository_source, :investigation_runs).recent
    @incidents = @incidents.where(status: params[:status]) if params[:status].present?
    @incidents = @incidents.where(severity: params[:severity]) if params[:severity].present?
    @incidents = @incidents.search_full_text(params[:q]) if params[:q].present?
  end

  def show
    @runs = @incident.investigation_runs.order(created_at: :desc)
    @comments = @incident.incident_comments.includes(:user)
    @active_run = if params[:run_id].present?
      @incident.investigation_runs.includes(:tool_calls, :citations).find(params[:run_id])
    else
      @incident.investigation_runs.includes(:tool_calls, :citations).order(created_at: :desc, id: :desc).first
    end
    @compare_run = if params[:compare_run_id].present?
      @incident.investigation_runs.includes(:citations).find_by(id: params[:compare_run_id])
    end
  end

  def new
    @incident = current_workspace.incidents.new(severity: "sev2")
    @repository_sources = current_workspace.repository_sources.order(:name)
  end

  def create
    @incident = current_workspace.incidents.new(incident_params)
    @incident.created_by = current_user

    if @incident.save
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "incident.created",
        resource: @incident,
        metadata: { severity: @incident.severity }
      )

      if params[:start_investigation] == "1"
        run = enqueue_investigation(@incident, requested_mode: params[:mode])
        redirect_to incident_path(@incident, run_id: run.id), notice: "Incident created and investigation started."
      else
        redirect_to incident_path(@incident), notice: "Incident created."
      end
    else
      @repository_sources = current_workspace.repository_sources.order(:name)
      render :new, status: :unprocessable_entity
    end
  end

  def investigate
    run = enqueue_investigation(@incident, requested_mode: params[:mode])
    redirect_to incident_path(@incident, run_id: run.id), notice: "Investigation started (#{run.mode} mode)."
  end

  def cancel_run
    run = @incident.investigation_runs.find(params[:run_id])
    if run.in_progress?
      run.update!(status: "cancelled", completed_at: Time.current)
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "investigation.cancelled",
        resource: run
      )
    end
    redirect_to incident_path(@incident, run_id: run.id), notice: "Investigation run cancelled."
  end

  def review
    @run = if params[:run_id].present?
      @incident.investigation_runs.includes(:citations, :tool_calls).find(params[:run_id])
    else
      @incident.latest_run
    end
    @draft = @run&.draft_payload || {}
  end

  def approve
    @run = params[:run_id].present? ? @incident.investigation_runs.find(params[:run_id]) : @incident.latest_run

    runbook = Runbooks::ApprovalService.new(
      workspace: current_workspace,
      actor: current_user,
      incident: @incident,
      investigation_run: @run
    ).call(approval_params)

    redirect_to runbook_path(runbook), notice: "Runbook approved and published to workspace MCP index."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to review_incident_path(@incident, run_id: @run&.id), alert: e.message
  end

  def resolve
    @incident.update!(status: "resolved")
    AuditEvent.record!(workspace: current_workspace, actor: current_user, action: "incident.resolved", resource: @incident)
    redirect_to incident_path(@incident), notice: "Incident marked as resolved."
  end

  def reopen
    @incident.update!(status: "open")
    AuditEvent.record!(workspace: current_workspace, actor: current_user, action: "incident.reopened", resource: @incident)
    redirect_to incident_path(@incident), notice: "Incident reopened."
  end

  def destroy
    title = @incident.title
    @incident.destroy!
    AuditEvent.record!(workspace: current_workspace, actor: current_user, action: "incident.deleted", metadata: { title: title })
    redirect_to incidents_path, notice: "Incident '#{title}' deleted."
  end

  private

  def set_incident
    @incident = current_workspace.incidents.find(params[:id])
  end

  def incident_params
    params.require(:incident).permit(:title, :severity, :repository_source_id, :raw_input)
  end

  def approval_params
    {
      title: params[:title],
      tags: params[:tags],
      summary: params[:summary],
      timeline: params[:timeline_json],
      root_cause_hypotheses: params[:hypotheses_json],
      steps: params[:steps_json],
      verification_checks: params[:checks_json]
    }
  end

  def enqueue_investigation(incident, requested_mode: nil)
    mode = if requested_mode == "replay" || !Ai::Client.live_configured?
      "replay"
    else
      "live"
    end

    run = incident.investigation_runs.create!(status: "queued", mode: mode, max_steps: 10)
    if mode == "replay"
      Investigations::RunJob.perform_now(run.id)
    else
      Investigations::RunJob.perform_later(run.id)
    end
    run
  end
end
