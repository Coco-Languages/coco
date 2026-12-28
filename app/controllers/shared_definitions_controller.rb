# Compartir una definición con un link público (SharedDefinition, /d/:token). Por ahora vive solo
# detrás del menú del inicio, "Compartir una definición con un amigo" (Michael, 2026-12-24: no armar
# la experiencia alrededor de esto hasta saber si alguien más que él lo usa).
#   new:    el formulario: la palabra, su oración y los dos idiomas (el de la palabra y el del amigo)
#   search: consulta el diccionario (DictionaryLookup: reciclar → acepciones → llamada completa) con
#           ese par, p. ej. una palabra en inglés explicada en español para un amigo salvadoreño, y
#           abre su página para compartir. No deja entrada: no eres tú quien la está aprendiendo.
#   show:   la página pública, en el idioma de quien la recibe. Quien la compartió ve una vista previa
#           y el botón de compartir; un admin puede además invitar a ese amigo a Coco (invite).
#   invite: crea una Invitation de un solo uso para esa definición y deja el link con ?i=token. El
#           token de la definición no cambia: el mismo link público sin ?i= sigue sin invitar.
#   save:   quien la recibe y estudia esa palabra la guarda y elige su carta.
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
    # lo de quien compartió (vista previa, botón, pie de idiomas) va en SU idioma de interfaz, el de
    # todo Coco, no en el del amigo; el pie lo cambia y lo guarda como en el resto de la app
    @sharer_locale = ui_locale if @sharer
    # ?i=: la invitación personal que viaja con este link; abrirla (o su vista previa) no la gasta
    @invitation = @shared.invitations.open.find_by(token: params[:i].to_s) if params[:i].present?
    @shared.increment!(:views_count) unless @sharer || prefetch? || bot?
  end

  # POST /d/:token/guardar: "Añadir al mazo", para quien la recibe con ese par de idiomas. Queda en
  # su recorrido y sigue en el selector de cartas.
  def save
    definition = shared
    user_language = definition.study_language_of(current_user) or return head :not_found

    result = CaptureSearch.from_shared(definition, user_language: user_language)
    redirect_to new_term_card_path(result.term, respuesta: result.response.id)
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

    # solo consultar: explicarle una palabra a otro no es aprenderla, así que no te deja entrada
    answer = DictionaryLookup.new(
      user: current_user, language: language, native_language: native,
      params: { word_or_phrase: word, context_sentence: params[:context].to_s.strip, mode_hint: "meaning" }
    ).call
    shared = SharedDefinition.snapshot!(user: current_user, answer: answer, word: word,
                                        context: params[:context].to_s.strip, language: language, native_language: native)
    redirect_to shared_definition_path(shared.token, nuevo: 1)
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    redirect_to new_share_path(back), alert: t("searches.create.failed")
  end

  private

  def shared
    SharedDefinition.includes(:user, :language, :native_language).find_by!(token: params[:token].to_s)
  end

  def offered(code)
    Language.for_code!(code) if Language::OFFERED.key?(code.to_s)
  end

  # La página sale en el idioma de quien la recibe (el de la explicación) si la interfaz lo tiene;
  # para el amigo, el pie de idiomas (?locale=) manda. Quien la compartió la ve siempre como su amigo:
  # su pie cambia solo su idioma (show, @sharer_locale).
  def shared_locale(&action)
    owner_id, native = SharedDefinition.where(token: params[:token].to_s).joins(:native_language).pick(:user_id, "languages.code")
    chosen = supported_locale(params[:locale]) unless current_user && current_user.id == owner_id
    locale = chosen || supported_locale(native) || browser_locale || I18n.default_locale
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
