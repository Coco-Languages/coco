class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :require_login
  helper_method :current_user, :current_language

  private

  # Sesión de la web: una cookie firmada con el id. La API de la extensión usa JWT (Api::BaseController).
  def current_user
    @current_user ||= User.includes(user_languages: :language).find_by(id: session[:user_id]) if session[:user_id]
  end

  # La web opera siempre sobre el idioma activo de la cuenta (un UserLanguage).
  def current_language
    @current_language ||= current_user&.active_language
  end

  def native_language
    current_user.native_language
  end

  def require_login
    redirect_to login_path unless current_user
  end
end
