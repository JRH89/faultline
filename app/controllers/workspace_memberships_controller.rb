class WorkspaceMembershipsController < ApplicationController
  def destroy
    membership = current_workspace.workspace_memberships.find(params[:id])
    if membership.user_id == current_workspace.owner_id
      return redirect_to settings_path, alert: "Cannot remove the workspace owner."
    end

    email = membership.user.email_address
    membership.destroy!
    AuditEvent.record!(
      workspace: current_workspace,
      actor: current_user,
      action: "workspace.member_removed",
      metadata: { email_address: email }
    )
    redirect_to settings_path, notice: "Removed #{email} from #{current_workspace.name}."
  end
end
