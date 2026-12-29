# Crear cuenta (Bienvenida v4 de Paco, 20/12/2026): solo nombre, correo, contraseña y el código de
# invitación (INVITE_CODE) o una invitación personal (?i=token, Invitation, de un solo uso). Sin ninguna
# de las dos, el registro está cerrado. Los idiomas, el nivel y la meta diaria se eligen después, en la
# bienvenida (OnboardingController; Michael, 16/12: "no preguntarlos dos veces"). Llegando desde una
# definición compartida (?d=token), la bienvenida preelige los idiomas del amigo y al terminar vuelve a
# esa definición. El registro completo (teléfono, Google) está en coco-hq/BACKLOG.md.
class RegistrationsController < ApplicationController
  skip_before_action :require_login, :require_onboarding
  before_action :set_invitation_and_shared

  class InvitationUsed < StandardError; end

  def new
  end

  def create
    unless invite_ok?
      flash.now[:alert] = t(".bad_invite")
      return render :new, status: :unprocessable_content
    end

    user = User.new(name: params[:name], email: params[:email], password: params[:password])
    User.transaction do
      user.save!
      # solo un registro exitoso gasta la invitación, y una sola vez (si otro la usó mientras tanto, nada)
      raise InvitationUsed if @invitation && !code_ok? && !@invitation.redeem!(user)
    end
    Rails.logger.info("[share] signup user #{user.id} from shared definition #{@shared.id} invitation #{@invitation&.id}") if @shared
    # adónde iba antes de crear la cuenta (el Atajo de iOS, o la definición compartida): al terminar la bienvenida
    path = start_session(user)
    session[:after_onboarding] = @shared ? shared_definition_path(@shared.token) : path
    redirect_to onboarding_path(native: @shared&.native_language&.code, learn: @shared&.language&.code)
  rescue InvitationUsed
    @invitation = nil
    flash.now[:alert] = t(".bad_invite")
    render :new, status: :unprocessable_content
  rescue ActiveRecord::RecordInvalid
    flash.now[:alert] = user.errors.full_messages.to_sentence
    render :new, status: :unprocessable_content
  end

  private

  def set_invitation_and_shared
    @invitation = Invitation.open.includes(:shared_definition).find_by(token: params[:i].to_s) if params[:i].present?
    @shared = @invitation&.shared_definition
    @shared ||= SharedDefinition.find_by(token: params[:d].to_s) if params[:d].present?
  end

  def invite_ok?
    @invitation.present? || code_ok?
  end

  def code_ok?
    code = ENV["INVITE_CODE"].to_s
    code.present? && params[:invite_code].present? &&
      ActiveSupport::SecurityUtils.secure_compare(code.upcase, params[:invite_code].to_s.strip.upcase)
  end
end
