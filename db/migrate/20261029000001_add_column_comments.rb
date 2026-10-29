# Solo comentarios (COMMENT ON COLUMN): documentan en schema.rb las columnas que no se explican
# solas. No toca datos ni estructura.
class AddColumnComments < ActiveRecord::Migration[8.1]
  COMMENTS = {
    ai_responses: {
      question: "nil = la respuesta inicial al capturar; texto = una pregunta de seguimiento",
      response_json: "La respuesta tal como se mostró (log); el contenido vivo está en senses / sense_translations",
      meta: "Traza de la búsqueda: modelo, segundos y tokens de cada llamada, camino (recycled_from, reused_sense, " \
            "picker_*, translator_*, late_picker_*), sense_id, lookup_key, lo buscado y su oración. Ver SearchTrace"
    },
    captured_terms: {
      language_id: "El idioma META de la búsqueda (lo que aprendes), no el del término",
      term: "La entrada de la lista: el lema ('correr'), o lo seleccionado si no hay lema",
      form: "La forma vista si difiere del lema ('corriste'); se muestra 'correr (corriste)'",
      translation: "El gloss ya pegado en una línea, para la lista",
      context: "La oración donde apareció",
      context_url: "Solo el origen http(s) de la página; nil en sitios privados",
      state: "0 captured, 1 on_list, 2 learned, 3 discarded",
      priority_score: "Legado: solo desempate para entradas viejas sin banda",
      frequency_level: "Banda de frecuencia de la acepción: número bajo = más frecuente; ordena la lista",
      transparency: "Sin uso desde 2026-10-26 (cognados fuera del prompt)",
      sense_id: "La acepción del diccionario a la que apunta la entrada"
    },
    flashcards: {
      card_type: "0 definition, 1 term_translation, 2 phrase_translation",
      front: "Texto propio de la carta: no cambia si la acepción se fusiona o reescribe",
      back: "Texto propio de la carta: no cambia si la acepción se fusiona o reescribe",
      extra: "Pista opcional ('hint') en el idioma nativo",
      step: "-1 y 0 = aprendiendo (intervalos fijos); 1+ = graduada",
      interval: "Días (float) hasta el próximo repaso",
      ease_factor: "Factor de facilidad SM-2"
    },
    flashcard_repetitions: {
      quality: "La nota dada al estudiar",
      days_late: "Días de atraso respecto a la fecha prevista"
    },
    inflections: {
      form: "Forma conjugada o flexionada, en minúsculas ('fui'); puede tener varios lemas (ir, ser)",
      source: "'list' = sembrada de lemmatization-lists (LemmaList); 'ai' = la dijo el AI Dictionary"
    },
    lemmas: {
      text: "Cómo se muestra ('echar de menos')",
      key: "Versión normalizada en minúsculas para buscar y deduplicar"
    },
    revoked_tokens: {
      jti: "Id de un JWT de la extensión cerrado con logout: ese token ya no entra"
    },
    sense_examples: {
      sentence: "La oración real donde alguien encontró esta acepción",
      context_url: "Solo el origen http(s); nil en sitios privados. Sin él, no se muestra a otros usuarios",
      contextual_meaning: "Lo que esta oración añade, en el idioma meta (nota 'En esta oración')",
      contextual_meaning_native: "La misma nota en el idioma nativo de quien la vio",
      native_language_id: "El idioma de contextual_meaning_native"
    },
    sense_translations: {
      data: "La parte de UN idioma nativo: gloss_translation, primary_meaning, base_meaning, base_connection, " \
            "example_translations (Sense.native_part)"
    },
    senses: {
      language_id: "El idioma meta: una acepción por idioma meta, compartida por todos los usuarios y nativos",
      data: "Solo la parte en el idioma meta: disambiguator, significado, base_meaning/base_connection, ejemplos, " \
            "banda, registro, región, understood_by (Sense.target_part)",
      merged_into_id: "Si se fusionó: la acepción que la absorbió. Queda como historial; Sense.live la excluye",
      merged_at: "Cuándo se fusionó",
      merge_meta: "Por qué se fusionó: model, choice (1 = primer candidato), candidates (ids comparados) y, " \
                  "tras un '¿No es este sentido?', rejected_id y sentence"
    },
    user_languages: {
      native: "Idioma nativo del usuario",
      active: "El idioma que está aprendiendo ahora (la web opera sobre este)",
      fluency_level: "Nivel del usuario en ese idioma, en las mismas bandas que frequency_level"
    }
  }.freeze

  def up
    COMMENTS.each { |table, columns| columns.each { |column, comment| change_column_comment table, column, comment } }
  end

  def down
    COMMENTS.each { |table, columns| columns.each_key { |column| change_column_comment table, column, nil } }
  end
end
