class SessionsController < ApplicationController
  skip_before_action :require_login, :require_onboarding

  # ?d=: "Ya tengo cuenta" desde una definición compartida; al entrar, vuelve a ella
  def new
    session[:return_to] = shared_definition_path(params[:d].to_s) if params[:d].present?
  end

  def create
    user = User.find_by(email: params[:email].to_s.strip.downcase)
    if user&.authenticate(params[:password].to_s)
      redirect_to start_session(user)
    else
      flash.now[:alert] = t(".invalid")
      render :new, status: :unprocessable_content
    end
  end

  def destroy
    reset_session
    redirect_to login_path
  end
end
