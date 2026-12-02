class WorkspaceInvitationsMailer < ApplicationMailer
  def invite(invitation)
    @invitation = invitation
    @workspace = invitation.workspace
    @accept_url = accept_invitation_page_url(invitation.token)
    mail(
      to: invitation.email_address,
      subject: "You've been invited to #{@workspace.name} on Faultline"
    )
  end
end
