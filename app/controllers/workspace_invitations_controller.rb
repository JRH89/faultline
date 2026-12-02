class WorkspaceInvitationsController < ApplicationController
  allow_unauthenticated_access only: %i[show accept]

  def create
    invitation = current_workspace.workspace_invitations.new(
      email_address: params[:email_address],
      role: params[:role].presence || "member",
      invited_by: current_user
    )

    if invitation.save
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "workspace.invitation_created",
        resource: invitation,
        metadata: { email_address: invitation.email_address, role: invitation.role }
      )
      WorkspaceInvitationsMailer.invite(invitation).deliver_later
      flash[:new_invite_url] = accept_invitation_page_url(invitation.token)
      redirect_to settings_path, notice: "Invitation sent to #{invitation.email_address}. You can also copy the invite link below."
    else
      redirect_to settings_path, alert: invitation.errors.full_messages.to_sentence
    end
  end

  def show
    @invitation = WorkspaceInvitation.find_by(token: params[:token])
    if @invitation.nil? || !@invitation.pending?
      redirect_to root_path, alert: "This workspace invitation is invalid or has expired."
    end
  end

  def accept
    @invitation = WorkspaceInvitation.find_by!(token: params[:token])
    unless @invitation.pending?
      return redirect_to root_path, alert: "This workspace invitation is no longer valid."
    end

    user = if authenticated?
      current_user
    else
      existing = User.find_by(email_address: @invitation.email_address)
      if existing
        return redirect_to new_session_path, alert: "An account for #{@invitation.email_address} already exists. Please sign in to accept the invitation."
      end

      new_user = User.new(
        name: params[:name],
        email_address: @invitation.email_address,
        password: params[:password],
        password_confirmation: params[:password_confirmation]
      )
      unless new_user.save
        flash.now[:alert] = new_user.errors.full_messages.to_sentence
        return render :show, status: :unprocessable_entity
      end
      start_new_session_for(new_user)
      new_user
    end

    @invitation.accept!(user)
    cookies.signed.permanent[:workspace_id] = { value: @invitation.workspace_id, httponly: true, same_site: :lax }
    redirect_to dashboard_path, notice: "Joined #{@invitation.workspace.name}!"
  end

  def destroy
    invitation = current_workspace.workspace_invitations.find(params[:id])
    invitation.destroy!
    redirect_to settings_path, notice: "Invitation revoked."
  end
end
