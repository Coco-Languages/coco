# La API JSON de la extensión. Mismo contrato que la app vieja (cocomio-languages): mismas rutas,
# mismos parámetros, mismo JWT en `Authorization`.
class Api::BaseController < ActionController::API
  include UiLocale

  # Los textos que la API devuelve (el porqué del veredicto, los intervalos, los errores) salen en
  # el idioma de Accept-Language; sin él, en español, como antes.
  around_action { |_, action| I18n.with_locale(browser_locale || I18n.default_locale, &action) }

  private

  def authenticate_user!
    @current_user = ApiToken.user_for(request.headers["Authorization"])
    render json: { error: "You need to sign in or sign up before continuing." }, status: :unauthorized if @current_user.nil?
  end

  attr_reader :current_user
end
