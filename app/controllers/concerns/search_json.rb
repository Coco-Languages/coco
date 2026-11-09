# La respuesta de una búsqueda en la API de la extensión (search, other_sense, search_stream).
module SearchJson
  private

  def search_params
    params.permit(:word_or_phrase, :context_sentence, :context_url, :mode_hint, :known_language_hint)
  end

  # `sense` (puede ser null): la acepción del diccionario de Coco, sus otros ejemplos reales y si
  # se puede rechazar ("¿No es este sentido?"). Campo nuevo: la extensión vieja lo ignora.
  # `language_names`: cada idioma en su propio idioma, para el selector de la definición
  # ("Español · English"). Campo nuevo: la extensión vieja lo ignora.
  # `language_codes`: el código de cada uno, para que la extensión abra "¿cómo digo?" en el idioma
  # meta si su interfaz está en él (como terms/show). Campo nuevo.
  def search_json(result)
    { captured_term: TermSummary.for(result.term, @user_language), response: result.data,
      sense: Sense.summary_for(result.term.reload, current_user),
      language_names: { target: result.term.language.endonym, native: current_user.native_language&.endonym },
      language_codes: { target: result.term.language.code, native: current_user.native_language&.code } }
  end
end
