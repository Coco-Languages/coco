# POST /api/v1/ai_dictionary/search_stream: la búsqueda de la extensión en dos tiempos. Mismos
# parámetros que search; la respuesta es NDJSON (un objeto JSON por línea):
#   {"head": {captured_term, response}}  en cuanto la IA escribe la cabeza (gloss, banda, etiquetas);
#                                          captured_term sin id ni state. No llega si se recicla.
#                                          En "¿cómo digo?" llega con la primera opción exact y otra
#                                          vez con cada una (response.translation_options).
#   {"result": <lo mismo que search>}    al final
#   {"error": "..."}                     si la IA falla
# Una extensión vieja no la conoce, y una extensión nueva contra un servidor viejo recibe 404 y
# cae a search.
class Api::V1::SearchStreamsController < Api::BaseController
  include ActionController::Live
  before_action :authenticate_user!
  include StudyLanguage
  include SearchJson

  def create
    if params[:word_or_phrase].blank?
      return render json: { error: "word_or_phrase es requerido" }, status: :unprocessable_content
    end

    response.headers["Content-Type"] = "application/x-ndjson"
    response.headers["Cache-Control"] = "no-cache" # sin esto Rack::ETag junta todo antes de mandar
    response.headers["X-Accel-Buffering"] = "no"
    searched = params[:word_or_phrase].strip
    result = CaptureSearch.new(user_language: @user_language, native_language: @native_language, params: search_params).call do |head|
      summary = TermSummary.for_head(head, searched, @user_language)
      write(head: { captured_term: summary, response: head, seen: TermSummary.seen(head, searched, summary["term"]),
                    sentence_fix: SentenceFix.new(params[:context_sentence], head).as_json })
    end
    write(result: search_json(result))
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    write(error: I18n.t("api.search_failed"))
  rescue StandardError => e
    # Un error inesperado con el stream ya abierto Rails solo lo deja en el log: se reporta aquí
    # (Sentry) y el usuario ve el aviso de error en vez de una búsqueda colgada.
    Rails.error.report(e, handled: false)
    write(error: I18n.t("api.search_failed"))
  ensure
    response.stream.close
  end

  private

  # Si la extensión cerró el popover, la búsqueda sigue: el término queda capturado igual.
  def write(object)
    response.stream.write("#{object.to_json}\n") unless @gone
  rescue ActionController::Live::ClientDisconnected, IOError
    @gone = true
  end
end
