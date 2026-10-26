# El idioma sobre el que opera la API (lista, mazo): el activo de la cuenta, o el que mande la
# extensión en `language_role_id` (el nombre viene de la app vieja; es el id de UserLanguage).
# Un id que no es tuyo cae al activo: la extensión guarda el id entre sesiones y servidores, así
# que puede traer uno de la app vieja o de otra cuenta.
module StudyLanguage
  extend ActiveSupport::Concern

  included do
    before_action :set_study_language
  end

  private

  def set_study_language
    languages = current_user.user_languages.includes(:language).to_a
    @native_language = languages.find(&:native)&.language
    @user_language = languages.find { |ul| ul.id == params[:language_role_id].to_i && !ul.native } if params[:language_role_id].present?
    @user_language ||= current_user.active_language

    render json: { error: I18n.t("api.no_such_language") }, status: :not_found if @user_language.nil?
  end
end
