# Experimento 2 (Michael, 25/12): que la IA diga qué pasa en ESTA oración antes de generalizar. Va encima del
# orden de hoy: «opciones» no pasó su vara tal como está (traducciones en otro idioma). Si se arregla y gana,
# BASE pasa a "opciones" y no cambia nada más.
#
#   (BASE)                     frase traducida → lema → seña → definición            la app
#   traduccion-interpretacion  frase traducida → qué pasa → lema → seña → definición  (propuesta de Claude)
#   interpretacion-traduccion  qué pasa → frase traducida → lema → seña → definición  (Michael)
#
# Los dos nuevos llevan el mismo prompt y los mismos campos: solo cambia el orden. sentence_meaning es
# trabajo interno (no se muestra); contextual_meaning sigue donde estaba. El registro y la región van pegados a la
# frase, para que se muestren juntos.
module Orders
  BASE = ALL.fetch("hoy")

  # Una regla general, sin ejemplos: con uno de «had» no sabríamos si mejoró el diccionario o esa palabra
  SENTENCE_MEANING = <<~PROMPT.indent(3)
    SENTENCE_MEANING. What the analyzed unit means in THIS sentence: one short, plain
    sentence in the target language that says what is going on (who does what, or what
    happens to whom). It is working material, not shown to the learner, so be literal
    and specific. It settles the sense: form_translation says this same thing in the
    native language, and the lemma's gloss, definition and examples generalize this
    meaning and no other. An empty string if context_sentence is empty or
    detected_case is not target_language.

  PROMPT

  first = BASE.schema[:properties].keys.take_while { |k| k != :analyzed_unit }.map(&:to_s)
  phrase = %w[analyzed_unit form_translation register region]
  { "traduccion-interpretacion" => phrase + %w[sentence_meaning], "interpretacion-traduccion" => %w[sentence_meaning] + phrase }.each do |name, keys|
    define name,
      schema: reorder(BASE.schema, first + keys + %w[lemma short_gloss], add: { sentence_meaning: { type: "string" } }),
      prompt: ->(text) { insert(BASE.prompt.call(text), "   LEMMA. In lemma put the dictionary form", SENTENCE_MEANING) },
      # el campo nuevo también dice su idioma, como los demás y en las mismas palabras (AiDictionary::FIELD_LANGUAGES)
      message: ->(search) {
        target = Language.english_name(search[:target_language])
        "sentence_meaning is written in #{target}." unless AiDictionary::FIELD_LANGUAGES_SKIPPED.include?(target)
      },
      phrase: phrase, option: BASE.option
  end
end
