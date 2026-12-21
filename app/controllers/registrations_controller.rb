# Crear cuenta (Bienvenida v4 de Paco, 20/12/2026): solo nombre, correo, contraseña y código de
# invitación. Los idiomas, el nivel y la meta diaria se eligen después, en la bienvenida
# (OnboardingController; Michael, 16/12: "no preguntarlos dos veces"). Sin INVITE_CODE configurado,
# el registro está cerrado. El registro completo (teléfono, Google) está en coco-hq/BACKLOG.md.
class RegistrationsController < ApplicationController
  skip_before_action :require_login, :require_onboarding

  def new
  end

  def create
    unless invite_ok?
      flash.now[:alert] = t(".bad_invite")
      return render :new, status: :unprocessable_content
    end

    user = User.new(name: params[:name], email: params[:email], password: params[:password])
    if user.save
      # adónde iba antes de crear la cuenta (el Atajo de iOS): al terminar la bienvenida
      session[:after_onboarding] = start_session(user)
      redirect_to onboarding_path
    else
      flash.now[:alert] = user.errors.full_messages.to_sentence
      render :new, status: :unprocessable_content
    end
  end

  private

  def invite_ok?
    code = ENV["INVITE_CODE"].to_s
    code.present? && ActiveSupport::SecurityUtils.secure_compare(code.upcase, params[:invite_code].to_s.strip.upcase)
  end
end
