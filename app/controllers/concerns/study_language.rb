# El idioma sobre el que opera la API (lista, mazo): el activo de la cuenta, o el que mande la
# extensión en `language_role_id` (el nombre viene de la app vieja; es el id de UserLanguage).
module StudyLanguage
  extend ActiveSupport::Concern

  included do
    before_action :set_study_language
  end

  private

  def set_study_language
    languages = current_user.user_languages.includes(:language).to_a
    @native_language = languages.find(&:native)&.language
    @user_language = if params[:language_role_id].present?
                       languages.find { |ul| ul.id == params[:language_role_id].to_i && !ul.native }
                     else
                       current_user.active_language
                     end

    render json: { error: "No tienes ese idioma" }, status: :not_found if @user_language.nil?
  end
end
