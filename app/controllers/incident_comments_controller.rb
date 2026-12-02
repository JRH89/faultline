class IncidentCommentsController < ApplicationController
  before_action :set_incident

  def create
    comment = @incident.incident_comments.new(body: params[:body], user: current_user)
    if comment.save
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "incident.commented",
        resource: @incident,
        metadata: { comment_id: comment.id }
      )
      redirect_to incident_path(@incident), notice: "Note added to incident timeline."
    else
      redirect_to incident_path(@incident), alert: comment.errors.full_messages.to_sentence
    end
  end

  def destroy
    comment = @incident.incident_comments.find(params[:id])
    unless comment.user_id == current_user.id || current_workspace.owner_id == current_user.id
      return redirect_to incident_path(@incident), alert: "You can only delete your own notes."
    end

    comment.destroy!
    redirect_to incident_path(@incident), notice: "Note deleted."
  end

  private

  def set_incident
    @incident = current_workspace.incidents.find(params[:incident_id])
  end
end
