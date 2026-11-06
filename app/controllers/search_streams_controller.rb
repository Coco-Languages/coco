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

    result = CaptureSearch.new(
      user_language: current_language, native_language: native_language,
      params: { word_or_phrase: word, context_sentence: params[:context].to_s.strip,
                mode_hint: params[:mode].presence || "meaning" }
    ).call { |head| write(answer(render_to_string(partial: "searches/head", formats: :html, locals: { head: head, searched: word, no_context: params[:context].blank? }))) }
    write(helpers.turbo_stream_action_tag(:visit, url: term_path(result.term, buscado: word, sin_oracion: (1 if params[:context].blank?))))
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    write(answer(helpers.tag.p(t("searches.create.failed"), class: "aidict-notice")))
  rescue StandardError => e
    # Un error inesperado con el stream ya abierto Rails solo lo deja en el log: se reporta aquí
    # (Sentry) y el usuario ve el aviso de error en vez de una búsqueda colgada.
    Rails.error.report(e, handled: false)
    write(answer(helpers.tag.p(t("searches.create.failed"), class: "aidict-notice")))
  ensure
    response.stream.close
  end

  private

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
