# La búsqueda en dos tiempos: la misma búsqueda que SearchesController#create, pero la respuesta es
# un stream de <turbo-stream>. Primero la cabeza (término, gloss, etiquetas y banda) en cuanto la IA
# la escribe, luego un "visit" a la página del término con el matiz. Lo lee search_controller.js;
# sin JS (o si falla) el formulario cae al POST /buscar de siempre.
class SearchStreamsController < ApplicationController
  include ActionController::Live

  # POST /buscar/vivo
  def create
    response.headers["Content-Type"] = "text/vnd.turbo-stream.html; charset=utf-8"
    response.headers["Cache-Control"] = "no-cache" # sin esto Rack::ETag junta todo antes de mandar
    response.headers["X-Accel-Buffering"] = "no"
    word = params[:word].to_s.strip
    return write(answer(helpers.tag.p(t("searches.create.blank"), class: "aidict-notice"))) if word.blank?

    @from_content = library_content(params[:contenido])
    result = CaptureSearch.new(
      user_language: current_language, native_language: native_language,
      params: { word_or_phrase: word, context_sentence: params[:context].to_s.strip,
                mode_hint: params[:mode].presence || "meaning", content_id: @from_content&.id }
    ).call do |head|
      # "¿cómo digo?": las opciones llegan una por una; tras la primera solo cambia su lista
      if @head_shown
        write(helpers.turbo_stream.update("search-options", render_to_string(partial: "dictionary/options", formats: :html, locals: { options: head["translation_options"], live: true })))
        next
      end

      # la página entera, con el esqueleto de la del término: al llegar esa, la cabeza no se mueve. Se
      # reemplaza el contenedor y no solo lo de adentro: el del inicio (.home) tiene otros márgenes
      page = render_to_string(partial: "searches/head", formats: :html, locals: { head: head, searched: word, no_context: params[:context].blank? })
      write(helpers.turbo_stream.replace("search-page", helpers.tag.div(page, class: "aidict-page", id: "search-page")))
      @head_shown = true
    end
    # de_una: la respuesta llegó entera, sin cabeza antes (acepción reusada o reciclada); la página
    # la muestra toda al instante, sin fundido (terms/show)
    # respuesta: la respuesta exacta de ESTA búsqueda (también si se reusó una fila vieja), para que la
    # página muestre su oración y las cartas salgan de ella (revisión de Michael a coco#90).
    # contenido: de dónde salió ESTA búsqueda; la página del término lo pasa a la carta y a
    # "¿No es este sentido?" (revisión de Michael a coco#90 y #99).
    # visit-action replace: la búsqueda que arrancó sola (?go=1, desde Consumir o el Atajo) no deja su
    # paso en el historial, así un solo "atrás" vuelve al texto.
    url = term_path(result.term, buscado: word, sin_oracion: (1 if params[:context].blank?), de_una: (1 unless @head_shown),
                                 respuesta: result.response&.id, contenido: @from_content&.id,
                                 frase: (params[:frase] if @from_content))
    write(helpers.turbo_stream_action_tag(:visit, url: url, "visit-action": ("replace" if params[:reemplazar].present?)))
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    show_failure
  rescue StandardError => e
    # Un error inesperado con el stream ya abierto Rails solo lo deja en el log: se reporta aquí
    # (Sentry) y el usuario ve el aviso de error en vez de una búsqueda colgada.
    Rails.error.report(e, handled: false)
    show_failure
  ensure
    response.stream.close
  end

  private

  def show_failure
    # con la cabeza ya en pantalla, o en una búsqueda que arrancó sola (reemplazar: searches/_pending), el
    # buscador está plegado: se vuelve a abrir para avisar ahí, con la oración y el contenido de donde
    # venía (@from_content), para reintentar
    if @head_shown || params[:reemplazar].present?
      load_home
      write(helpers.turbo_stream.replace("search-page", render_to_string(template: "searches/new", formats: :html, layout: false)))
    end
    write(answer(helpers.tag.p(t("searches.create.failed"), class: "aidict-notice")))
  end

  def answer(html)
    helpers.turbo_stream.update("search-answer", html)
  end

  # Si el usuario cerró la página, la búsqueda sigue: el término queda capturado igual.
  def write(chunk)
    response.stream.write(chunk) unless @gone
  rescue ActionController::Live::ClientDisconnected, IOError
    @gone = true
  end
end
