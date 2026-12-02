class RunbooksController < ApplicationController
  before_action :set_runbook, only: %i[show edit update export archive restore]

  def index
    @runbooks = current_workspace.runbooks.includes(:current_revision, :source_incident).recent
    @runbooks = @runbooks.where(status: params[:status]) if params[:status].present?
    @runbooks = @runbooks.with_tag(params[:tag]) if params[:tag].present?
    @runbooks = @runbooks.search_full_text(params[:q]) if params[:q].present?
    @all_tags = current_workspace.runbooks.pluck(:tags).flatten.uniq.sort
  end

  def show
    @revisions = @runbook.revisions.includes(:approved_by)
    @revision = if params[:version].present?
      @runbook.revisions.find_by!(version_number: params[:version])
    else
      @runbook.current_revision || @revisions.first
    end
    @compare_revision = if params[:compare].present?
      @runbook.revisions.find_by(version_number: params[:compare])
    end
  end

  def edit
    @revision = @runbook.current_revision || @runbook.revisions.first
  end

  def update
    Runbooks::ApprovalService.new(
      workspace: current_workspace,
      actor: current_user,
      incident: @runbook.source_incident,
      runbook: @runbook
    ).call(
      title: params[:title],
      tags: params[:tags],
      summary: params[:summary],
      timeline: params[:timeline_json],
      root_cause_hypotheses: params[:hypotheses_json],
      steps: params[:steps_json],
      verification_checks: params[:checks_json]
    )

    redirect_to runbook_path(@runbook), notice: "New runbook revision approved and published."
  rescue ActiveRecord::RecordInvalid => e
    flash.now[:alert] = e.message
    @revision = @runbook.current_revision
    render :edit, status: :unprocessable_entity
  end

  def export
    send_data(
      @runbook.to_markdown,
      filename: "#{@runbook.slug}.md",
      type: "text/markdown; charset=utf-8",
      disposition: "attachment"
    )
  end

  def export_all
    approved = current_workspace.runbooks.approved.includes(:current_revision).order(:title)
    bundle = [
      "# #{current_workspace.name} — Approved Runbooks",
      "",
      "> Exported #{Time.current.utc.iso8601} · #{approved.count} approved runbook(s)",
      "",
      "---",
      ""
    ]
    approved.each do |rb|
      bundle << rb.to_markdown
      bundle << "\n---\n"
    end

    send_data(
      bundle.join("\n"),
      filename: "#{current_workspace.slug}-runbooks-#{Date.current.iso8601}.md",
      type: "text/markdown; charset=utf-8",
      disposition: "attachment"
    )
  end

  def archive
    @runbook.update!(status: "archived")
    AuditEvent.record!(
      workspace: current_workspace,
      actor: current_user,
      action: "runbook.archived",
      resource: @runbook,
      metadata: { slug: @runbook.slug }
    )
    redirect_to runbook_path(@runbook), notice: "Runbook archived and removed from /mcp index."
  end

  def restore
    @runbook.update!(status: "approved")
    AuditEvent.record!(
      workspace: current_workspace,
      actor: current_user,
      action: "runbook.restored",
      resource: @runbook,
      metadata: { slug: @runbook.slug }
    )
    redirect_to runbook_path(@runbook), notice: "Runbook restored to approved status and re-indexed on /mcp."
  end

  private

  def set_runbook
    @runbook = current_workspace.runbooks.find_by!(slug: params[:slug])
  end
end
