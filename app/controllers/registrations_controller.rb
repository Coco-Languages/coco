# Crear cuenta. Por ahora solo con el código de invitación (INVITE_CODE): sin código configurado,
# el registro está cerrado. El registro completo (teléfono, Google) está en coco-hq/BACKLOG.md.
# Un link de una definición compartida (?d=token, SharedDefinition) preelige los idiomas del amigo,
# y si quien la compartió lo marcó como invitación (#invite_open?), lo deja entrar sin código.
class RegistrationsController < ApplicationController
  skip_before_action :require_login
  before_action :set_shared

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
    end
    Rails.logger.info("[share] signup user #{user.id} from shared definition #{@shared.id}") if @shared
    redirect_to start_session(user)
  rescue ActiveRecord::RecordInvalid, KeyError
    flash.now[:alert] = user&.errors&.any? ? user.errors.full_messages.to_sentence : t(".check_data")
    render :new, status: :unprocessable_content
  end

  private

  def set_shared
    @shared = SharedDefinition.includes(:language, :native_language).find_by(token: params[:d].to_s) if params[:d].present?
  end

  def invite_ok?
    return true if @shared&.invite_open?

    code = ENV["INVITE_CODE"].to_s
    code.present? && ActiveSupport::SecurityUtils.secure_compare(code, params[:invite_code].to_s.strip)
  end
end
