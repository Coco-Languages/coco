# Compartir una definición con un link público (SharedDefinition, /d/:token).
#   show:   la página pública, en el idioma de quien la recibe, con "Crear cuenta" (el link es la invitación)
#   create: compartir lo que ves en tu página del término (tu par de idiomas)
#   search: buscar con otro par de idiomas, p. ej. una palabra en inglés explicada en español para
#           un amigo salvadoreño. Es la búsqueda de siempre (CaptureSearch: reciclar → acepciones →
#           llamada completa); solo cambia el par. La entrada queda en tu cuenta, en el idioma de la
#           palabra, como toda búsqueda (no en tu lista ni tu mazo), y se abre su página para compartir.
class SharedDefinitionsController < ApplicationController
  skip_before_action :require_login, only: :show
  skip_around_action :switch_locale, only: :show
  around_action :shared_locale, only: :show

  def show
    @shared = shared
    @sharer = current_user && current_user.id == @shared.user_id
    @shared.increment!(:views_count) unless @sharer || request.headers["Purpose"] == "prefetch" || bot?
  end

  # POST /compartir (term_id): lo que dice tu página del término, con la oración de esta búsqueda.
  def create
    term = current_language.captured_terms.includes(:ai_responses).find(params[:term_id])
    latest = term.ai_responses.select { |r| r.question.nil? }.max_by(&:created_at)
    return redirect_to(term_path(term)) unless latest

    shared = SharedDefinition.snapshot!(user: current_user, term: term, data: latest.response_json,
                                        word: params[:buscado].presence || latest.meta&.dig("searched_term").presence || term.term,
                                        context: latest.meta&.dig("context_sentence"),
                                        language: term.language,
                                        # la respuesta está en el nativo con que se buscó (una búsqueda para otro puede caer en tu entrada)
                                        native_language: Language.find_by(id: latest.meta&.dig("native_language_id")) || native_language)
    redirect_to shared_definition_path(shared.token, nuevo: 1)
  end

  # POST /buscar/para-otro (word, context, mode, language, native: códigos de idioma)
  def search
    word = params[:word].to_s.strip
    language = offered(params[:language])
    native = offered(params[:native])
    return redirect_to(root_path, alert: t("searches.create.blank")) if word.blank?
    return redirect_to(root_path(word: word, context: params[:context]), alert: t(".same_language")) if !language || !native || language == native

    result = CaptureSearch.new(
      user_language: user_language_for(language), native_language: native,
      params: { word_or_phrase: word, context_sentence: params[:context].to_s.strip,
                mode_hint: params[:mode].presence || "meaning" }
    ).call
    shared = SharedDefinition.snapshot!(user: current_user, term: result.term, data: result.data, word: word,
                                        context: params[:context].to_s.strip, language: language, native_language: native)
    redirect_to shared_definition_path(shared.token, nuevo: 1)
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    redirect_to root_path(word: word, context: params[:context]), alert: t("searches.create.failed")
  end

  # Un idioma que no estudias (o tu nativo): CaptureSearch solo necesita el idioma y dónde guardar
  # la entrada (user_id + language_id, como user_language.captured_terms).
  OtherLanguage = Struct.new(:user, :language) do
    def language_id = language.id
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

  # Las vistas previas de WhatsApp, iMessage, etc. no son visitas.
  def bot?
    request.user_agent.to_s.match?(/bot|crawl|spider|preview|facebookexternalhit|whatsapp|telegram|slack|discord|twitter/i)
  end
end
