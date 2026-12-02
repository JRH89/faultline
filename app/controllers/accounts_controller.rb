class AccountsController < ApplicationController
  def show
    @sessions = current_user.sessions.order(created_at: :desc)
  end

  def update
    if current_user.update(params.require(:user).permit(:name))
      redirect_to account_path, notice: "Profile updated."
    else
      @sessions = current_user.sessions.order(created_at: :desc)
      flash.now[:alert] = current_user.errors.full_messages.to_sentence
      render :show, status: :unprocessable_entity
    end
  end

  def update_password
    unless current_user.authenticate(params[:current_password])
      return redirect_to account_path, alert: "Current password is incorrect."
    end

    if current_user.update(password: params[:password], password_confirmation: params[:password_confirmation])
      current_user.sessions.where.not(id: Current.session.id).destroy_all
      redirect_to account_path, notice: "Password updated and all other sessions signed out."
    else
      redirect_to account_path, alert: current_user.errors.full_messages.to_sentence
    end
  end

  def revoke_session
    target = current_user.sessions.find(params[:id])
    if target.id == Current.session.id
      terminate_session
      redirect_to new_session_path, notice: "Signed out of current session."
    else
      target.destroy!
      redirect_to account_path, notice: "Session revoked."
    end
  end
end
