class IncidentsController < ApplicationController
  before_action :set_incident, only: %i[show export_postmortem investigate cancel_run review approve resolve reopen destroy]

  def index
    @incidents = filtered_incidents
    @status_counts = current_workspace.incidents.group(:status).count
    @total_incidents_count = @status_counts.values.sum
  end

  def export
    incidents = filtered_incidents
    headers = %w[id title severity status repository runs_count latest_verification_rate created_at updated_at]
    rows = [ format_csv_row(headers) ]
    incidents.each do |inc|
      latest = inc.latest_run
      rows << format_csv_row([
        inc.id,
        inc.title,
        inc.severity,
        inc.status,
        inc.repository_source&.name || "",
        inc.investigation_runs.size,
        latest&.verification_rate.present? ? "#{latest.verification_rate}%" : "",
        inc.created_at.utc.iso8601,
        inc.updated_at.utc.iso8601
      ])
    end

    send_data "#{rows.join("\n")}\n",
      filename: "#{current_workspace.slug}-incidents-#{Date.current.iso8601}.csv",
      type: "text/csv; charset=utf-8",
      disposition: "attachment"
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

  def export_postmortem
    run = @incident.investigation_runs.includes(:citations).order(created_at: :desc, id: :desc).first
    comments = @incident.incident_comments.includes(:user).order(created_at: :asc)
    draft = run&.draft_payload || {}

    lines = [
      "# Postmortem: #{@incident.title}",
      "",
      "- **Severity:** #{@incident.severity.upcase}",
      "- **Status:** #{@incident.status}",
      "- **Repository:** #{@incident.repository_source&.name || 'None'}",
      "- **Created:** #{@incident.created_at.utc.iso8601}",
      "- **Updated:** #{@incident.updated_at.utc.iso8601}"
    ]
    if run&.verification_rate.present?
      lines << "- **Citation Verification:** #{run.verification_rate}% (#{run.verification_summary['verified']}/#{run.verification_summary['total']} verified)"
    end
    lines << ""

    if draft["summary"].present?
      lines << "## Summary"
      lines << ""
      lines << draft["summary"].to_s.strip
      lines << ""
    end

    if Array(draft["root_cause_hypotheses"]).any?
      lines << "## Root Cause Hypotheses"
      lines << ""
      Array(draft["root_cause_hypotheses"]).each do |h|
        lines << "- **#{h['hypothesis']}** (`#{h['confidence'] || 'medium'}` confidence)"
        lines << "  - #{h['reasoning']}" if h["reasoning"].present?
      end
      lines << ""
    end

    if Array(draft["timeline"]).any?
      lines << "## Timeline"
      lines << ""
      Array(draft["timeline"]).each do |t|
        lines << "- **#{t['timestamp']}:** #{t['event']}"
      end
      lines << ""
    end

    if run && run.citations.any?
      lines << "## Verified Evidence Citations"
      lines << ""
      run.citations.each do |c|
        badge = c.verified? ? "VERIFIED" : "UNVERIFIED"
        lines << "- [#{badge}] `#{c.source_type}` — `#{c.locator}`"
      end
      lines << ""
    end

    if comments.any?
      lines << "## On-Call Notes"
      lines << ""
      comments.each do |comment|
        lines << "- **#{comment.user&.name || 'Responder'}** (#{comment.created_at.utc.strftime('%Y-%m-%d %H:%M UTC')}): #{comment.body}"
      end
      lines << ""
    end

    send_data "#{lines.join("\n")}\n",
      filename: "postmortem-#{@incident.id}-#{@incident.title.parameterize.truncate(40, omission: '')}.md",
      type: "text/markdown; charset=utf-8",
      disposition: "attachment"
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
    if current_workspace.monthly_run_limit_reached?
      return redirect_to incident_path(@incident), alert: "Monthly investigation limit reached for the #{current_workspace.plan} plan (#{current_workspace.plan_limits[:monthly_runs]}/mo). Upgrade your workspace plan to continue."
    end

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

  def filtered_incidents
    scope = current_workspace.incidents.includes(:repository_source, :investigation_runs).recent
    scope = scope.where(status: params[:status]) if params[:status].present?
    scope = scope.where(severity: params[:severity]) if params[:severity].present?
    scope = scope.search_full_text(params[:q]) if params[:q].present?
    scope
  end

  def sanitize_csv_cell(value)
    str = value.to_s
    str.match?(/\A[=+\-@\t\r]/) ? "'#{str}" : str
  end

  def format_csv_row(values)
    values.map do |v|
      str = sanitize_csv_cell(v)
      if str.include?(",") || str.include?('"') || str.include?("\n") || str.include?("\r")
        "\"#{str.gsub('"', '""')}\""
      else
        str
      end
    end.join(",")
  end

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
