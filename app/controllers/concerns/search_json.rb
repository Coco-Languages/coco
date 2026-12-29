# La respuesta de una búsqueda en la API de la extensión (search, other_sense, search_stream).
module SearchJson
  private

  # context_url: la extensión manda solo el dominio desde la 0.6.5; las anteriores, la dirección
  # completa. Se recorta aquí, antes de que nada la use.
  def search_params
    params.permit(:word_or_phrase, :context_sentence, :context_url, :mode_hint, :known_language_hint)
          .tap { |search| search[:context_url] = Sense.public_origin(search[:context_url]) if search.key?(:context_url) }
  end

  # `sense` (puede ser null): la acepción del diccionario de Coco, sus otros ejemplos reales y si
  # se puede rechazar ("¿No es este sentido?"). Campo nuevo: la extensión vieja lo ignora.
  # `language_names`: cada idioma en su propio idioma, para el selector de la definición
  # ("Español · English"). Campo nuevo: la extensión vieja lo ignora.
  # `language_codes`: el código de cada uno, para que la extensión abra "¿cómo digo?" en el idioma
  # meta si su interfaz está en él (como terms/show). Campo nuevo.
  # `response_id`: la AiResponse que se muestra. La extensión la devuelve al pedir las cartas
  # (flashcard_candidates), para que salgan de ESTA respuesta y no de otra búsqueda de la misma
  # entrada. Campo nuevo: la extensión vieja lo ignora.
  # `seen`: cómo aparece el término en esta búsqueda (TermSummary.seen: form, form_translation, here).
  # También va en la cabeza de search_stream. Campo nuevo: la extensión vieja lo ignora.
  # `sentence_fix`: en «¿cómo digo?», las erratas de tu oración que se corrigieron para la carta
  # ({sentence, changes: [{from, to}]}, SentenceFix); null si no hubo. También en la cabeza de search_stream.
  # Campo nuevo: la extensión vieja lo ignora.
  def search_json(result)
    { captured_term: TermSummary.for(result.term, @user_language), response: result.data,
      response_id: result.response&.id,
      sentence_fix: result.response&.sentence_fix&.as_json,
      seen: TermSummary.seen(result.data, params[:word_or_phrase].presence || result.response&.meta.to_h["searched_term"], result.term.term),
      sense: Sense.summary_for(result.term.reload, current_user, result.response),
      language_names: { target: result.term.language.endonym, native: current_user.native_language&.endonym },
      language_codes: { target: result.term.language.code, native: current_user.native_language&.code } }
  end
end
