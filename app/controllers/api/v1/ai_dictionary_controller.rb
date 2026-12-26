class Api::V1::AiDictionaryController < Api::BaseController
  before_action :authenticate_user!
  include StudyLanguage
  include SearchJson
  skip_before_action :set_study_language, only: %i[languages update_language timing]

  # GET /api/v1/my_languages: los idiomas que el usuario estudia, para el selector de la extensión.
  def languages
    languages = current_user.user_languages.includes(:language).reject(&:native)
    render json: {
      language_roles: languages.map do |ul|
        { id: ul.id, language_id: ul.language_id, name: ul.display_name, active: ul == current_user.active_language,
          fluency_level: ul.fluency_level }
      end
    }
  end

  # PUT /api/v1/my_languages/:id: params fluency_level (1-10)
  # Cambiar el nivel recalcula los veredictos de toda la lista sin llamar a la IA (ver CaptureVerdict).
  def update_language
    user_language = current_user.user_languages.find_by(id: params[:id], native: false)
    return render json: { error: I18n.t("api.no_such_language") }, status: :not_found if user_language.nil?

    level = params[:fluency_level].to_i
    return render json: { error: "fluency_level debe ir de 1 a 10" }, status: :unprocessable_content unless (1..10).cover?(level)

    user_language.update!(fluency_level: level)
    render json: { id: user_language.id, fluency_level: user_language.fluency_level }
  end

  # POST /api/v1/ai_dictionary/search: ver CaptureSearch para los parámetros.
  # Crea un CapturedTerm (state: captured) + su AiResponse inicial y devuelve la respuesta completa.
  def search
    if params[:word_or_phrase].blank?
      return render json: { error: "word_or_phrase es requerido" }, status: :unprocessable_content
    end

    result = CaptureSearch.new(user_language: @user_language, native_language: @native_language, params: search_params).call
    render json: search_json(result)
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    render json: { error: I18n.t("api.search_failed") }, status: :bad_gateway
  end

  # POST /api/v1/ai_dictionary/timing (response_id, first_useful, complete en segundos, surface: popover
  # o popup): lo que tardó en verse la respuesta (AiResponse#record_client_timing).
  def timing
    AiResponse.find_by(id: params[:response_id], user_id: current_user.id)
              &.record_client_timing(first_useful: params[:first_useful], complete: params[:complete], surface: params[:surface])
    head :no_content
  end

  # POST /api/v1/captured_terms/:id/other_sense: "¿No es este sentido?". Misma respuesta que search,
  # con la entrada nueva. response_id (opcional): la respuesta que se ve; sin él, la última. 422 si esa
  # respuesta no salió de reusar una acepción.
  def other_sense
    term = find_term || return
    result = SenseRejection.call(term: term, user_language: @user_language, native_language: @native_language,
                                 response_id: params[:response_id])
    return render json: { error: "No hay acepción reusada que rechazar" }, status: :unprocessable_content if result.nil?

    render json: search_json(result)
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    render json: { error: I18n.t("api.search_failed") }, status: :bad_gateway
  end

  # GET /api/v1/captured_terms: la lista de cosas por aprender, en orden de prioridad
  def list
    render json: { captured_terms: @user_language.captured_terms.prioritized_list.map { |ct| TermSummary.for(ct, @user_language) } }
  end

  # GET /api/v1/captured_terms/:id: la entrada completa con sus ai_responses
  def show
    term = find_term || return
    render json: {
      captured_term: TermSummary.for(term, @user_language),
      ai_responses: term.ai_responses.reject(&:rejected_at).sort_by(&:created_at).map do |r|
        { id: r.id, question: r.question, response: r.answer, created_at: r.created_at }
      end
    }
  end

  # PUT /api/v1/captured_terms/:id/add_to_list: la captura completa pasa a la lista, sin más decisiones.
  # Una entrada ya aprendida (tiene carta) no vuelve a la lista.
  def add_to_list
    term = find_term || return
    term.add_to_list!
    render json: { captured_term: TermSummary.for(term, @user_language) }
  end

  # PUT /api/v1/captured_terms/:id/discard
  def discard
    term = find_term || return
    term.update!(state: :discarded)
    render json: { captured_term: TermSummary.for(term, @user_language) }
  end

  # PUT /api/v1/captured_terms/:id/note: params: note (vacía = sin nota), note_was (la que se veía: CapturedTerm#edit_note!)
  def note
    term = find_term || return
    term = term.edit_note!(params[:note], was: params[:note_was])
    render json: { captured_term: TermSummary.for(term, @user_language) }
  end

  private

  def find_term
    term = @user_language.captured_terms.find_surviving(params[:id])
    render json: { error: "CapturedTerm no encontrado" }, status: :not_found if term.nil?
    term
  end
end
