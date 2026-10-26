# Crear cuenta. Por ahora solo con el código de invitación (INVITE_CODE): sin código configurado,
# el registro está cerrado. El registro completo (teléfono, Google) está en coco-hq/BACKLOG.md.
class RegistrationsController < ApplicationController
  skip_before_action :require_login

  def new
  end

  def create
    unless invite_ok?
      flash.now[:alert] = "Ese código de invitación no sirve."
      return render :new, status: :unprocessable_content
    end
    if params[:native] == params[:learning]
      flash.now[:alert] = "El idioma que aprendes tiene que ser distinto del tuyo."
      return render :new, status: :unprocessable_content
    end

    user = User.new(name: params[:name], email: params[:email], password: params[:password])
    User.transaction do
      user.save!
      user.user_languages.create!(language: Language.for_code!(params[:native]), native: true)
      user.user_languages.create!(language: Language.for_code!(params[:learning]), active: true,
                                  fluency_level: params[:fluency_level].presence)
    end
    reset_session
    session[:user_id] = user.id
    redirect_to root_path
  rescue ActiveRecord::RecordInvalid, KeyError
    flash.now[:alert] = user&.errors&.any? ? user.errors.full_messages.to_sentence : "Revisa los datos."
    render :new, status: :unprocessable_content
  end

  private

  def invite_ok?
    code = ENV["INVITE_CODE"].to_s
    code.present? && ActiveSupport::SecurityUtils.secure_compare(code, params[:invite_code].to_s.strip)
  end
end
