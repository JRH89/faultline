class RegistrationsController < ApplicationController
  allow_unauthenticated_access only: %i[new create]
  rate_limit to: 5, within: 5.minutes, only: :create, with: -> { redirect_to new_registration_path, alert: "Too many sign-up attempts. Please try again later." }

  def new
    redirect_to dashboard_path if authenticated?
    @user = User.new
  end

  def create
    @user = User.new(user_params)
    workspace_name = params[:workspace_name].presence || "#{@user.name}'s Workspace"

    ActiveRecord::Base.transaction do
      @user.save!
      workspace = Workspace.create!(name: workspace_name, owner: @user)
      WorkspaceMembership.create!(workspace: workspace, user: @user, role: "owner")
      AuditEvent.record!(
        workspace: workspace,
        actor: @user,
        action: "workspace.created",
        resource: workspace,
        metadata: { name: workspace.name }
      )
    end

    start_new_session_for(@user)
    redirect_to dashboard_path, notice: "Welcome to Faultline, #{@user.name}!"
  rescue ActiveRecord::RecordInvalid
    render :new, status: :unprocessable_entity
  end

  private

  def user_params
    params.require(:user).permit(:name, :email_address, :password, :password_confirmation)
  end
end
