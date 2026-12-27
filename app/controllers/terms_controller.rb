# La lista de cosas por aprender y el detalle de cada entrada.
class TermsController < ApplicationController
  before_action :set_term, except: :index

  # GET /lista: la banda más frecuente primero (los huecos más básicos del mapa). Top 5 destacado.
  def index
    @terms = current_language.captured_terms.prioritized_list.map { |term| TermSummary.for(term, current_language) }
  end

  # GET /terminos/:id: también es donde aterriza una búsqueda (?buscado=lo que se escribió).
  def show
    # La búsqueda que se ve: de ella salen la respuesta, la oración, "Leer este texto", el reporte y las
    # cartas, siempre la misma (revisión de Michael a coco#90). Con ?respuesta= (CaptureSearch), esa exacta,
    # también si se reusó una fila vieja (buscar A, luego B, luego A otra vez vuelve a la fila de A). Si ya
    # no está (la rechazaste en otra pestaña, y esta quedó vieja), la página de la entrada, no otra búsqueda.
    @response_record = @term.search_response(params[:respuesta])
    return redirect_to term_path(@term) if params[:respuesta].present? && @response_record.nil?

    # recién buscado sin ?respuesta=: la última
    @response_record = @term.searches.last if params[:buscado] && params[:respuesta].blank?
    @response = @response_record&.answer || @term.sense_answer
    @summary = TermSummary.for(@term, current_language)
    # la forma vista y su traducción ("fui" → "I went")
    @seen = TermSummary.seen(@response, params[:buscado] || @response_record&.meta.to_h["searched_term"] || @summary["form"] || @term.term, @term.term)
    # la oración: la de ESTA búsqueda, recién hecha o abierta desde la extensión (?respuesta=); en la lista, la
    # de la entrada. Sin ella, a los minutos ya no recuerdas dónde la viste.
    @context = params[:buscado] || params[:respuesta] ? @response_record&.meta&.dig("context_sentence") : @term.context
    @sense = Sense.summary_for(@term, current_user, @response_record)
    # recién buscado: el contenido de Consumir de donde salió ESTA búsqueda (solo de tu biblioteca y tu
    # idioma). Pasa a la carta y a "¿No es este sentido?" (revisión de Michael a coco#90 y #99)
    @search_content = library_content(params[:contenido]) if params[:buscado]
    # la carta sale de esta respuesta y, si venías de buscar, del contenido de ESTA búsqueda (vacío = de
    # ninguno), no del que la respuesta traiga de antes (revisión de Michael a coco#99)
    @card_params = { respuesta: @response_record&.id }
    if params[:buscado]
      @card_params.merge!(buscado: params[:buscado], contenido: @search_content&.id.to_s,
                          frase: (params[:frase] if @search_content).presence, sin_oracion: params[:sin_oracion].presence)
    end
    @card_params.compact!
  end

  # GET /terminos/:id/compartir (?respuesta=): congela esta definición en un link (SharedDefinition) y abre su
  # vista previa, donde se ve la oración antes de mandarla. Es GET porque la extensión solo abre una pestaña
  # (y si no hay sesión en la web, entrar vuelve aquí); repetirlo da el mismo link.
  def share
    response_record = @term.search_response(params[:respuesta])
    return redirect_to term_path(@term) if response_record.nil?

    shared = SharedDefinition.from_entry!(term: @term, response: response_record)
    redirect_to shared_definition_path(shared.token, nuevo: 1)
  end

  # PATCH /terminos/:id/lista: la captura completa pasa a la lista, sin más decisiones.
  def add_to_list
    @term.add_to_list!
    # sigues en la misma búsqueda (su oración, su contenido y el "atrás" al texto)
    redirect_to term_path(@term, **search_trail),
                notice: t(".notice")
  end

  # PATCH /terminos/:id/nota: tu nota sobre esta entrada (sale en el dorso de todas sus cartas).
  # Vacía = sin nota. Se edita desde la página de la palabra y desde "Editar carta".
  def note
    @term.edit_note!(params[:note], was: params[:note_was])
    redirect_back_or_to term_path(@term)
  end

  # PATCH /terminos/:id/descartar
  def discard
    @term.update!(state: :discarded)
    redirect_to terms_path
  end

  # PATCH /terminos/:id/otro-sentido: "¿No es este sentido?" (ver SenseRejection). respuesta = la que
  # se veía; contenido = de dónde salió esa búsqueda (la página lo manda solo si venías de buscar; si
  # no, el de la respuesta rechazada).
  def other_sense
    content_id = params.key?(:contenido) ? library_content(params[:contenido])&.id : :keep
    result = SenseRejection.call(term: @term, user_language: current_language, native_language: native_language,
                                 response_id: params[:respuesta], content_id: content_id)
    return redirect_to(term_path(@term)) if result.nil?

    searched = result.response&.meta.to_h["searched_term"]
    content_id = result.response&.content_id
    redirect_to term_path(result.term, buscado: searched.presence || result.term.term, de_una: 1,
                                       respuesta: result.response&.id, contenido: content_id,
                                       frase: (params[:frase].presence if content_id))
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    redirect_to term_path(@term), alert: t("searches.create.failed")
  end

  private

  def set_term
    @term = find_entry(params[:id])
  end
end
