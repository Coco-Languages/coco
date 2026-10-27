# "¿No es este sentido?": el selector reusó una acepción que no corresponde. Se vuelve a buscar la
# misma palabra en la misma oración con la llamada completa (acepción nueva), y la búsqueda
# equivocada se borra: no cuenta como encuentro ni queda como ejemplo de la acepción ajena.
class SenseRejection
  # Devuelve el CaptureSearch::Result nuevo, o nil si la última respuesta del término no salió de
  # reusar una acepción (no hay nada que rechazar). Lanza AiDictionary::Error si la IA falla.
  #
  # Con lock en la entrada: un doble toque (la extensión no deshabilita el botón) crearía dos
  # acepciones y dos entradas; el segundo espera y ya no encuentra nada que rechazar.
  def self.call(term:, user_language:, native_language:)
    term.with_lock do
      rejected = term.ai_responses.reload.select { |r| r.question.nil? }.max_by(&:created_at)
      next nil unless rejected&.meta.to_h["reused_sense"]

      meta = rejected.meta
      result = CaptureSearch.new(
        user_language: user_language, native_language: native_language,
        params: { word_or_phrase: meta["searched_term"], context_sentence: meta["context_sentence"],
                  context_url: meta["context_url"], mode_hint: meta["mode_hint"],
                  known_language_hint: meta["known_language_hint"], force_new_sense: true,
                  rejected_sense_id: meta["sense_id"] }
      ).call

      SenseExample.where(ai_response_id: rejected.id).destroy_all
      rejected.destroy!
      # si ya estaba en tu lista, lo que querías guardar era este sentido: la entrada nueva hereda la lista
      result.term.add_to_list! if term.state_on_list?
      # la entrada solo existía por la búsqueda equivocada: fuera, si no le queda nada (ni otras
      # búsquedas, ni preguntas de seguimiento, ni carta) y no la habías movido a la lista
      if result.term != term && term.ai_responses.reload.none? && term.flashcards.none? && !term.state_learned?
        term.destroy!
      end
      result
    end
  end
end
