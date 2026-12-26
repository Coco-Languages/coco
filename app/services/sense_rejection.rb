# "¿No es este sentido?": el selector reusó una acepción que no corresponde. Se vuelve a buscar la
# misma palabra en la misma oración con la llamada completa (acepción nueva), y la búsqueda
# equivocada se borra: no cuenta como encuentro ni queda como ejemplo de la acepción ajena.
class SenseRejection
  # Devuelve el CaptureSearch::Result nuevo, o nil si la respuesta no salió de reusar una acepción
  # (no hay nada que rechazar). Lanza AiDictionary::Error si la IA falla.
  #
  # response_id: la respuesta que el usuario está viendo (buscar A, luego B, luego A otra vez vuelve a
  # la fila de A, que no es la última: revisión de Michael a coco#90). Solo una de esta entrada; si no
  # es de aquí, nada que rechazar. Sin él (una extensión de antes), la última, como antes.
  # content_id: el contenido de donde salió la búsqueda nueva. :keep = el de la respuesta rechazada.
  # Quien llama lo valida (solo uno de tu biblioteca y tu idioma).
  #
  # Un doble toque (o dos pestañas) crearía dos acepciones y dos entradas: antes de llamar a la IA se toma el
  # turno (rejection_started_at, en un solo UPDATE), y el segundo ya no encuentra nada que rechazar. La llamada
  # tarda segundos, así que va fuera de toda transacción: no retiene una conexión ni bloquea la entrada.
  #
  # La búsqueda sigue contando como siempre hasta que la nueva está guardada; recién ahí se borra o se marca
  # (clean_up, una sola transacción). Así nada queda a medias: si la IA falla, todo sigue como estaba; si el
  # servidor se reinicia en medio, el turno caduca y se puede rechazar otra vez.
  def self.call(term:, user_language:, native_language:, response_id: nil, content_id: :keep)
    rejected = response_id.present? ? term.search_response(response_id) : term.searches.last
    return nil unless rejected&.rejectable? && claim(rejected)

    begin
      result = search_again(rejected, user_language, native_language, content_id)
      clean_up(rejected, result.response)
      result
    ensure
      AiResponse.where(id: rejected.id).update_all(rejection_started_at: nil)
    end
  end

  # Más de lo que puede tardar la llamada completa con todos sus reintentos (unos 3 minutos)
  CLAIM = 5.minutes

  def self.claim(rejected)
    AiResponse.searches.where(id: rejected.id)
              .where("rejection_started_at IS NULL OR rejection_started_at < ?", CLAIM.ago)
              .update_all(rejection_started_at: Time.current) == 1
  end

  def self.search_again(rejected, user_language, native_language, content_id)
    meta = rejected.meta
    CaptureSearch.new(
      user_language: user_language, native_language: native_language,
      params: { word_or_phrase: meta["searched_term"], context_sentence: meta["context_sentence"],
                context_url: meta["context_url"], mode_hint: meta["mode_hint"],
                known_language_hint: meta["known_language_hint"], force_new_sense: true,
                rejected_sense_id: meta["sense_id"],
                content_id: content_id == :keep ? rejected.content_id : content_id }
    ).call
  end

  # Si algo falla, no se toca nada y se avisa: la respuesta nueva ya está guardada y se enseña; la de antes se
  # queda, y se puede volver a rechazar.
  def self.clean_up(rejected, response)
    with_entries(rejected, response) do |term, fresh|
      SenseExample.where(ai_response_id: rejected.id).destroy_all
      # una carta que ya salió de ella la necesita (sus pistas, «Ver más»): se queda, marcada, solo para esa carta
      Flashcard.where(ai_response_id: rejected.id).none? ? rejected.destroy! : rejected.update!(rejected_at: Time.current)
      next if fresh.id == term.id

      # la entrada solo existía por la búsqueda equivocada: fuera, si no le queda nada (ni otras
      # búsquedas, ni preguntas de seguimiento, ni carta). Tu nota y el día que la guardaste pasan a la nueva
      leftover = term.ai_responses.none? && term.flashcards.none? && !term.state_learned?
      fresh.keep_from!(term) if leftover
      # si ya estaba en tu lista, lo que querías guardar era este sentido: la entrada nueva hereda la lista
      fresh.add_to_list! if term.state_on_list?
      term.destroy! if leftover
    end
  rescue StandardError => e
    Rails.logger.error("SenseRejection: la búsqueda #{rejected.id} se rechazó, pero no se pudo limpiar: #{e.class}: #{e.message}")
    Rails.error.report(e, handled: true)
  end

  # term: la entrada de la búsqueda rechazada; fresh: la de la nueva (la misma, si no había otro sentido), las dos
  # bloqueadas y recién leídas, por si mientras contestaba la IA les hiciste una carta o una nota. Una fusión
  # pudo mover las búsquedas a otra entrada justo antes del lock: se suelta y se empieza otra vez.
  def self.with_entries(rejected, response)
    ids = -> { [ rejected, response ].map { |row| row.reload.captured_term_id } }
    loop do
      settled = CapturedTerm.transaction do
        wanted = ids.call
        locked = CapturedTerm.where(id: wanted).lock_in_order!.index_by(&:id)
        next false if ids.call != wanted

        yield(*locked.values_at(*wanted))
        true
      end
      break if settled
    end
  end

  private_class_method :claim, :search_again, :clean_up, :with_entries
end
