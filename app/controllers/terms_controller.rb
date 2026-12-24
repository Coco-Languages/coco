# La lista de cosas por aprender y el detalle de cada entrada.
class TermsController < ApplicationController
  before_action :set_term, except: :index

  # GET /lista: la banda más frecuente primero (los huecos más básicos del mapa). Top 5 destacado.
  def index
    @terms = current_language.captured_terms.prioritized_list.map { |term| TermSummary.for(term, current_language) }
  end

  # GET /terminos/:id: también es donde aterriza una búsqueda (?buscado=lo que se escribió).
  def show
    @summary = TermSummary.for(@term, current_language)
    initial = @term.ai_responses.select { |r| r.question.nil? }
    # Recién buscado, la respuesta exacta de ESTA búsqueda (?respuesta=, de CaptureSearch): también
    # cuando se reusó una fila vieja (buscar A, luego B, luego A otra vez vuelve a la fila de A, que no
    # es la última). Solo una de esta entrada. De ella salen la oración, "Leer este texto" y las
    # cartas, siempre la misma (revisión de Michael a coco#90).
    searched = initial.find { |r| r.id == params[:respuesta].to_i } if params[:respuesta].present?
    # la respuesta que se ve; su id viaja en "Añadir al mazo" para que las cartas salgan de ESTA
    @response_record = searched || initial.min_by(&:created_at)
    @response = @response_record&.response_json
    # sin ?respuesta= (el POST de antes, "¿No es este sentido?"): la última, como antes
    this_search = searched || initial.max_by(&:created_at)
    # recién buscado: la traducción de la forma de ESTA búsqueda ("fui" → "I went")
    @form_translation = params[:buscado] ? this_search&.response_json&.dig("form_translation") : @summary["form_translation"]
    # la oración: recién buscado, la de ESTA búsqueda (la entrada guarda la de la primera captura);
    # en la lista, la de la entrada. Sin ella, a los minutos ya no recuerdas dónde la viste.
    @context = params[:buscado] ? this_search&.meta&.dig("context_sentence") : @term.context
    @sense = Sense.summary_for(@term, current_user, @response_record)
    # recién buscado: el contenido de Consumir de donde salió ESTA búsqueda (solo de tu biblioteca y tu
    # idioma). Pasa a la carta y a "¿No es este sentido?" (revisión de Michael a coco#90 y #99)
    @search_content = library_content(params[:contenido]) if params[:buscado]
    # "atrás" vuelve al texto, en la oración que tocaste: en el iPhone (la app de la pantalla de
    # inicio) no hay botón de atrás del navegador (Michael, 23/12/2026)
    @back_to_content = content_path(@search_content, anchor: ("frase-#{params[:frase].to_i}" if params[:frase].present?)) if @search_content
    # la carta sale de esta respuesta y, si venías de buscar, del contenido de ESTA búsqueda (vacío = de
    # ninguno), no del que la respuesta traiga de antes (revisión de Michael a coco#99)
    @card_params = { respuesta: @response_record&.id }
    if params[:buscado]
      @card_params.merge!(buscado: params[:buscado], contenido: @search_content&.id.to_s,
                          frase: (params[:frase] if @search_content).presence, sin_oracion: params[:sin_oracion].presence)
    end
    @card_params.compact!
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
    @term.update!(note: params[:note].to_s.strip.presence)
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
    @term = current_language.captured_terms.includes(:ai_responses).find(params[:id])
  end
end
