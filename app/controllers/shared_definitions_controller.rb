# Compartir una definición con un link público (SharedDefinition, /d/:token). Por ahora vive solo
# detrás del menú del inicio, "Compartir una definición con un amigo" (Michael, 2026-12-24: no armar
# la experiencia alrededor de esto hasta saber si alguien más que él lo usa).
#   new:    el formulario: la palabra, su oración y los dos idiomas (el de la palabra y el del amigo)
#   search: la búsqueda de siempre (CaptureSearch: reciclar → acepciones → llamada completa) con
#           ese par, p. ej. una palabra en inglés explicada en español para un amigo salvadoreño. La
#           entrada queda en tu cuenta, en el idioma de la palabra, como toda búsqueda (no en tu lista
#           ni tu mazo), y se abre su página para compartir.
#   show:   la página pública, en el idioma de quien la recibe. Quien la compartió ve una vista previa
#           y el botón de compartir; un admin puede además invitar a ese amigo a Coco (invite).
#   invite: crea una Invitation de un solo uso para esa definición y deja el link con ?i=token. El
#           token de la definición no cambia: el mismo link público sin ?i= sigue sin invitar.
#   feedback / feedback_note: "¿Te quedó claro?" 👍 / 👎 y, con 👎, qué parte no. Sin cuenta.
class SharedDefinitionsController < ApplicationController
  PUBLIC = %i[show feedback feedback_note].freeze
  skip_before_action :require_login, only: PUBLIC
  skip_around_action :switch_locale, only: PUBLIC
  around_action :shared_locale, only: PUBLIC
  rate_limit to: 20, within: 10.minutes, only: %i[feedback feedback_note]

  def show
    @shared = shared
    @sharer = current_user && current_user.id == @shared.user_id
    # lo de quien compartió (vista previa, botón) va en su idioma de interfaz, no en el del amigo
    @sharer_locale = supported_locale(params[:locale]) || supported_locale(cookies[:locale]) || supported_locale(current_user.native_language&.code) || I18n.locale if @sharer
    # ?i=: la invitación personal que viaja con este link; abrirla (o su vista previa) no la gasta
    @invitation = @shared.invitations.open.find_by(token: params[:i].to_s) if params[:i].present?
    @shared.increment!(:views_count) unless @sharer || prefetch? || bot?
  end

  # POST /d/:token/invitacion: "Invitar también a mi amigo a Coco". Cada vez, una invitación nueva
  # (una por amigo): la misma definición puede ir a cinco amigos e invitar solo a dos.
  def invite
    shared_definition = SharedDefinition.find_by!(token: params[:token].to_s, user_id: current_user.id)
    head :not_found and return unless current_user.admin?

    invitation = shared_definition.invitations.create!(created_by: current_user)
    redirect_to shared_definition_path(shared_definition.token, i: invitation.token)
  end

  # POST /d/:token/opinion (helpful: "1" / "0"). Responde el mismo turbo-frame: gracias, o con 👎 el
  # campo opcional de qué no quedó claro. La sesión recuerda cuáles son suyas, para poder añadir la nota.
  def feedback
    @shared = shared
    @feedback = @shared.feedbacks.create!(helpful: params[:helpful] == "1", user: current_user)
    (session[:feedback_ids] ||= []) << @feedback.id
    session[:feedback_ids] = session[:feedback_ids].last(20)
    render partial: "shared_definitions/feedback", locals: { shared: @shared, feedback: @feedback }
  end

  # PATCH /d/:token/opinion/:id (note)
  def feedback_note
    @shared = shared
    @feedback = @shared.feedbacks.find(params[:id])
    head :not_found and return unless Array(session[:feedback_ids]).include?(@feedback.id)

    @feedback.update!(note: params[:note].to_s.strip.first(2000).presence)
    render partial: "shared_definitions/feedback", locals: { shared: @shared, feedback: @feedback, done: true }
  end

  # GET /compartir: por defecto, la palabra en tu idioma explicada en el que estudias (el caso de
  # Michael: inglés para un amigo hispanohablante); después, el último par que usaste (cookie).
  def new
    last = cookies[:share_pair].to_s.split(":")
    @language = params[:language].presence || last[0].presence || native_language&.code
    @native = params[:native].presence || last[1].presence || current_language&.language&.code
  end

  # POST /compartir (word, context, language, native: códigos de idioma)
  def search
    word = params[:word].to_s.strip
    language = offered(params[:language])
    native = offered(params[:native])
    back = { word: word.presence, context: params[:context].presence, language: params[:language], native: params[:native] }.compact
    return redirect_to(new_share_path(back), alert: t("searches.create.blank")) if word.blank?
    return redirect_to(new_share_path(back), alert: t(".same_language")) if !language || !native || language == native

    cookies.permanent[:share_pair] = "#{language.code}:#{native.code}"

    result = CaptureSearch.new(
      user_language: user_language_for(language), native_language: native,
      params: { word_or_phrase: word, context_sentence: params[:context].to_s.strip, mode_hint: "meaning" }
    ).call
    shared = SharedDefinition.snapshot!(user: current_user, term: result.term, data: result.data, word: word,
                                        context: params[:context].to_s.strip, language: language, native_language: native)
    redirect_to shared_definition_path(shared.token, nuevo: 1)
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    redirect_to new_share_path(back), alert: t("searches.create.failed")
  end

  # Un idioma que no estudias (o tu nativo): CaptureSearch solo necesita el idioma y dónde guardar
  # la entrada (user_id + language_id, como user_language.captured_terms).
  OtherLanguage = Struct.new(:user, :language) do
    def language_id = language.id
    def user_id = user.id
    def fluency_level = nil
    def captured_terms = CapturedTerm.where(user_id: user.id, language_id: language.id)
  end

  private

  def shared
    SharedDefinition.includes(:user, :language, :native_language).find_by!(token: params[:token].to_s)
  end

  def user_language_for(language)
    current_user.user_languages.find { |ul| ul.language_id == language.id } || OtherLanguage.new(current_user, language)
  end

  def offered(code)
    Language.for_code!(code) if Language::OFFERED.key?(code.to_s)
  end

  # La página sale en el idioma de quien la recibe (el de la explicación) si la interfaz lo tiene;
  # el pie de idiomas (?locale=) manda.
  def shared_locale(&action)
    native = SharedDefinition.where(token: params[:token].to_s).joins(:native_language).pick("languages.code")
    locale = supported_locale(params[:locale]) || supported_locale(native) || browser_locale || I18n.default_locale
    I18n.with_locale(locale, &action)
  end

  # El navegador (o Turbo) que carga la página por adelantado tampoco es una visita.
  def prefetch?
    %w[Purpose Sec-Purpose X-Sec-Purpose].any? { |name| request.headers[name].to_s.include?("prefetch") }
  end

  # Las vistas previas de WhatsApp, iMessage, etc. no son visitas.
  def bot?
    request.user_agent.to_s.match?(/bot|crawl|spider|preview|facebookexternalhit|whatsapp|telegram|slack|discord|twitter/i)
  end
end
