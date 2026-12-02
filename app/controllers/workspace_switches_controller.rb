class WorkspaceSwitchesController < ApplicationController
  def create
    workspace = current_user.workspaces.find(params[:workspace_id])
    cookies.signed.permanent[:workspace_id] = { value: workspace.id, httponly: true, same_site: :lax }
    Current.workspace = workspace
    redirect_to dashboard_path, notice: "Switched to #{workspace.name}."
  end
end
