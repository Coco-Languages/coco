# "¿No es este sentido?": el selector reusó una acepción que no corresponde. Se vuelve a buscar la
# misma palabra en la misma oración con la llamada completa (acepción nueva), y la búsqueda
# equivocada se borra: no cuenta como encuentro ni queda como ejemplo de la acepción ajena.
class SenseRejection
  # Devuelve el CaptureSearch::Result nuevo, o nil si la última respuesta del término no salió de
  # reusar una acepción (no hay nada que rechazar). Lanza AiDictionary::Error si la IA falla.
  def self.call(term:, user_language:, native_language:)
    rejected = term.ai_responses.select { |r| r.question.nil? }.max_by(&:created_at)
    return nil unless rejected&.meta.to_h["reused_sense"]

    meta = rejected.meta
    result = CaptureSearch.new(
      user_language: user_language, native_language: native_language,
      params: { word_or_phrase: meta["searched_term"], context_sentence: meta["context_sentence"],
                context_url: meta["context_url"], force_new_sense: true }
    ).call

    SenseExample.where(ai_response_id: rejected.id).destroy_all
    rejected.destroy!
    # la entrada solo existía por la búsqueda equivocada: fuera (si no tiene carta)
    if result.term != term && term.ai_responses.reload.none? { |r| r.question.nil? } && term.flashcards.none?
      term.destroy!
    end
    result
  end
end
