# Crear cuenta. Por ahora solo con el código de invitación (INVITE_CODE) o una invitación personal
# (?i=token, Invitation, de un solo uso): sin ninguna de las dos, el registro está cerrado. El
# registro completo (teléfono, Google) está en coco-hq/BACKLOG.md.
# Llegando desde una definición compartida (?d=token) se preeligen los idiomas del amigo, y al
# terminar vuelve a esa definición.
class RegistrationsController < ApplicationController
  skip_before_action :require_login
  before_action :set_invitation_and_shared

  class InvitationUsed < StandardError; end

  def new
  end

  def create
    unless invite_ok?
      flash.now[:alert] = t(".bad_invite")
      return render :new, status: :unprocessable_content
    end
    if params[:native] == params[:learning]
      flash.now[:alert] = t(".same_language")
      return render :new, status: :unprocessable_content
    end

    user = User.new(name: params[:name], email: params[:email], password: params[:password])
    User.transaction do
      user.save!
      user.user_languages.create!(language: Language.for_code!(params[:native]), native: true)
      user.user_languages.create!(language: Language.for_code!(params[:learning]), active: true,
                                  fluency_level: params[:fluency_level].presence)
      # solo un registro exitoso gasta la invitación, y una sola vez (si otro la usó mientras tanto, nada)
      raise InvitationUsed if @invitation && !code_ok? && !@invitation.redeem!(user)
    end
    Rails.logger.info("[share] signup user #{user.id} from shared definition #{@shared.id} invitation #{@invitation&.id}") if @shared
    path = start_session(user)
    redirect_to @shared ? shared_definition_path(@shared.token) : path
  rescue InvitationUsed
    @invitation = nil
    flash.now[:alert] = t(".bad_invite")
    render :new, status: :unprocessable_content
  rescue ActiveRecord::RecordInvalid, KeyError
    flash.now[:alert] = user&.errors&.any? ? user.errors.full_messages.to_sentence : t(".check_data")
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
      ActiveSupport::SecurityUtils.secure_compare(code, params[:invite_code].to_s.strip)
  end
end
