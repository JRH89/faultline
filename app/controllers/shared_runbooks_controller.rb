class SharedRunbooksController < ApplicationController
  allow_unauthenticated_access

  def show
    @runbook = Runbook.approved.includes(:current_revision, :workspace).find_by(public_share_token: params[:token])
    unless @runbook
      return render file: Rails.public_path.join("404.html"), status: :not_found, layout: false
    end

    @revision = @runbook.current_revision
  end
end
