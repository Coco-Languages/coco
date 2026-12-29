class ApplicationController < ActionController::Base
  include UiLocale

  # Lo que Coco usa de verdad (import maps, CSS :has), no el `:modern` de Rails, que pide iOS 17.2 y
  # Chrome 120: un iPhone 8 o X se queda en iOS 16.7, y a quien le mandan una definición le salía
  # "navegador no compatible".
  allow_browser versions: { safari: 16.4, chrome: 109, firefox: 121, opera: 95, ie: false }

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  around_action :switch_locale
  before_action :require_login
  before_action :require_onboarding
  around_action :use_time_zone
  before_action :tag_error_reports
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

  # Idioma de la interfaz: el que eligió (cookie) > su idioma nativo > el del navegador > español.
  # Paco ve Coco en español y Michael en inglés sin tocar nada.
  def switch_locale(&action)
    I18n.with_locale(ui_locale, &action)
  end

  # ?locale= (el pie de idiomas) lo elige y queda en la cookie para todo Coco.
  def ui_locale
    if (chosen = supported_locale(params[:locale]))
      cookies.permanent[:locale] = chosen
    end
    chosen || supported_locale(cookies[:locale]) ||
      supported_locale(current_user&.native_language&.code) || browser_locale || I18n.default_locale
  end

  # El día de estudio corre en la zona del usuario (Fsrs.day_start). El layout pone su zona del
  # navegador en la cookie `tz`; se guarda en la cuenta para que la API la use también.
  # Si no llega (o llega una que Rails no conoce), queda en el log con "[tz]" y la cuenta sigue
  # sin zona: /admin/busquedas lista quién no la tiene.
  def use_time_zone(&action)
    tz = cookies[:tz]
    if current_user && ActiveSupport::TimeZone[tz.to_s]
      current_user.update_column(:time_zone, tz) if tz != current_user.time_zone
    elsif current_user && (tz.present? || current_user.time_zone.nil?)
      Rails.logger.warn("[tz] user #{current_user.id}: cookie tz #{tz.inspect} no sirve; " \
                        "zona guardada #{current_user.time_zone.inspect}")
    end
    Time.use_zone(current_user&.study_time_zone || Time.zone_default, &action)
  end

  # Sentry: quién tuvo el error (solo el id).
  def tag_error_reports
    Sentry.set_user(id: current_user.id) if current_user
  end

  def require_login
    return if current_user

    # El Atajo de iOS abre /?word=...&context=...: tras entrar, volver ahí con los parámetros.
    session[:return_to] = request.fullpath if request.get? && request.format.html?
    # quien llega a la app sin cuenta ve primero la portada de la bienvenida (Paco, Bienvenida v4)
    redirect_to request.path == "/" ? welcome_path : login_path
  end

  # Una cuenta nueva aún no eligió idiomas ni nivel: primero la bienvenida (OnboardingController).
  def require_onboarding
    redirect_to onboarding_path if current_user && current_language.nil? && request.format.html?
  end

  # Inicia sesión y devuelve adónde ir: la página que pidió antes de entrar, o la búsqueda.
  # Solo rutas locales ("/..."), nunca "//otro-sitio".
  def start_session(user)
    return_to = session[:return_to].to_s
    reset_session
    session[:user_id] = user.id
    return_to.start_with?("/") && !return_to.start_with?("//") ? return_to : root_path
  end

  # Lo que el inicio muestra (racha, avance de hoy, cartas de hoy). Lo arma el controlador, no la
  # vista, para que la vista no haga consultas por su cuenta (Michael, 21/12/2026).
  # GET /?word=&go=1: una palabra tocada en Consumir, una opción de "¿cómo digo?", el Atajo. Pinta el
  # esqueleto del término (searches/_pending), no el inicio. SearchStreamsController también pinta
  # searches/new (un fallo), por eso vive aquí.
  def auto_search?
    controller_name == "searches" && request.get? && params[:go].present? && params[:word].present?
  end
  helper_method :auto_search?

  def load_home
    @activity = DailyActivity.new(current_user, current_language)
    @review_progress = current_language.flashcards.day_progress
    @language_map = LanguageMap.new(current_language)
    # «Sigue explorando»: lo último que agregaste en Consumir y, después, las lecturas de Coco que todavía
    # no abriste (Michael, 24/12/2026)
    @recent_inputs = Content.inputs_of(current_user, current_language.language_id).for_cards.limit(10).to_a
    @samples = SampleContent.not_added_by(current_user, current_language.language)
  end

  # La búsqueda de donde vienes, tal como llega a la página de la palabra (TermsController#show): lo que
  # escribiste, la respuesta exacta, el contenido (vacío = de ninguno) y la oración del texto. Viaja por
  # la lista, la carta (elegirla, volver atrás, un error, otra opción de "¿cómo digo?") y de vuelta, para
  # que nada termine en la respuesta o el contenido de otra búsqueda (revisión de Michael a coco#99).
  SEARCH_TRAIL = %i[buscado respuesta contenido frase sin_oracion].freeze

  def search_trail
    params.permit(*SEARCH_TRAIL).to_h.symbolize_keys
  end

  # Una entrada tuya por id, también de un idioma que no es el activo: la extensión busca en el que elijas ahí,
  # y «Abrir en Coco» trae a la página de esa palabra. Toda la petición corre entonces en el idioma de la
  # entrada (su nivel, su mazo, su contenido); el activo de la cuenta no cambia.
  def find_entry(id)
    term = current_user.captured_terms.includes(:ai_responses).find_surviving(id) or raise ActiveRecord::RecordNotFound
    @current_language = current_user.study_languages.find { |studied| studied.language_id == term.language_id } or raise ActiveRecord::RecordNotFound
    term
  end

  def active_language?
    current_language == current_user.active_language
  end

  # Un contenido de Consumir que llega por id (?contenido=, el campo oculto de la búsqueda): solo si está
  # en tu biblioteca y es del idioma que estudias; si no, nil, como si no hubiera llegado.
  def library_content(id)
    return if id.blank?

    current_user.contents.where(language_id: current_language.language_id).find_by(id: id)
  end
end
