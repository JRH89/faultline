class RepositorySourcesController < ApplicationController
  def create
    if current_workspace.repo_limit_reached?
      return redirect_to settings_path, alert: "Repository limit reached for the #{current_workspace.plan} plan (#{current_workspace.plan_limits[:repos]} max). Upgrade your workspace plan to add more."
    end

    source = current_workspace.repository_sources.new(repository_source_params)
    if source.save
      source.sync!
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "repository_source.created",
        resource: source,
        metadata: { name: source.name, source_type: source.source_type }
      )
      redirect_to settings_path, notice: "Repository '#{source.name}' added (sync status: #{source.sync_status})."
    else
      redirect_to settings_path, alert: source.errors.full_messages.to_sentence
    end
  end

  def sync
    source = current_workspace.repository_sources.find(params[:id])
    if source.sync!
      redirect_to settings_path, notice: "Repository '#{source.name}' synced successfully."
    else
      redirect_to settings_path, alert: "Sync failed: #{source.sync_error}"
    end
  end

  def destroy
    source = current_workspace.repository_sources.find(params[:id])
    source.destroy!
    redirect_to settings_path, notice: "Repository '#{source.name}' removed."
  end

  private

  def repository_source_params
    params.require(:repository_source).permit(:name, :source_type, :repo_url, :default_branch, :access_token, :webhook_secret)
  end
end
