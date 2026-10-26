# La API JSON de la extensión. Mismo contrato que la app vieja (cocomio-languages): mismas rutas,
# mismos parámetros, mismo JWT en `Authorization`.
class Api::BaseController < ActionController::API
  private

  def authenticate_user!
    @current_user = ApiToken.user_for(request.headers["Authorization"])
    render json: { error: "You need to sign in or sign up before continuing." }, status: :unauthorized if @current_user.nil?
  end

  attr_reader :current_user
end
