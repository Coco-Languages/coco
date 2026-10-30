# El selector barato del diccionario por acepciones: ¿alguna de las acepciones guardadas es el
# sentido de esta palabra en esta oración? Si sí, se reusa (rápido y gratis), y en la misma llamada
# escribe la nota "En esta oración" (lo que esta oración agrega, o nada); si no, la llamada
# completa del AI Dictionary crea una acepción nueva. Diseño: coco-hq/docs/diccionario-por-acepciones.md.
#
# Nunca rompe la búsqueda: cualquier error (API, timeout, JSON) cuenta como "ninguna" y se sigue
# con la llamada completa.
class SensePicker
  MODEL_DEFAULT = "claude-haiku-5-5".freeze
  # la fusión corre en segundo plano (nadie espera): vale un modelo más fino, porque fusionar dos
  # sentidos distintos es el error caro
  DEDUPE_MODEL_DEFAULT = "claude-sonnet-5-5".freeze
  # mediana 1.4 s, p90 1.8 s (shakedown del 2026-10-30); un pico de 7 s es mejor cortarlo y
  # seguir con la llamada completa que hacer esperar al usuario
  TIMEOUT = 4
  # la fusión piensa (adaptive): nadie la espera y fusionar mal es el error caro. El thinking
  # cuenta dentro de max_tokens, así que necesita más margen y más tiempo
  DEDUPE_TIMEOUT = 90
  DEDUPE_MAX_TOKENS = 16_000

  PICK_SENSE_PROMPT = <<~PROMPT.freeze
    You are the index of a dictionary of word senses for language learners. You receive a
    searched word or phrase, the sentence it appeared in, and a numbered list of senses
    already stored (lemma — sense — explanation). Senses are grouped by lemma: the searched
    word may come inflected ("corriste" → "correr", "went" → "go").

    You return the choice (the number of the matching sense, or 0) and, only when you picked a
    sense, a short "in this sentence" note and the translation of the searched form (both
    explained at the end).

    Pick the sense that matches the sense in which the word is used in that sentence. A sense
    matches when a learner would understand it as the same idea, even if the stored
    explanation uses different words than you would or its examples are about other things
    ("pasar el verano en la playa" and "pasar tres horas estudiando" are the same sense:
    spending time).
    If the word is part of a fixed expression present in the sentence (e.g. "onda" in
    "¿qué onda?", "up" in "give up", "menos" in "la echo de menos") and there is a sense for
    that expression, pick the expression's sense, whichever of its words was searched.
    Judge by meaning, not by construction: the same meaning with different grammar around it (a gerund, an infinitive, another preposition) is the same sense, even if
    the stored explanation mentions only one construction.
    A regional sense applies whenever the sentence uses the word with that meaning: you don't
    need to know where the speaker is from.

    Answer 0 if none matches: a different idea, a different part of speech, a regional use
    with its own meaning ("padre" = cool in Mexico is not "padre" = father), or if you are
    unsure. Picking wrong is much worse than answering 0:
    with 0 a new definition is generated; with a wrong pick the learner learns a meaning that
    isn't the right one.
    Before picking, check: would a learner who reads only that explanation understand this
    sentence correctly? Inflection and grammar (plural, gender, tense, the construction around
    it) never make a different sense; a different or narrower idea does, even a related one.

    Decide the choice FIRST, on its own: the note never justifies a pick. If explaining the
    word in this sentence would need a meaning the sense doesn't give, that is a different
    sense: answer 0, so that a new definition is written.

    Only if you picked a sense, the "in this sentence" note. It is not about the word's meaning
    (the definition, shown right above it, already covers that); it is about what surrounds the
    word in this sentence. First classify it in note_kind:
    - irony: the speaker means something other than (or the opposite of) the literal words:
      irony, sarcasm, a joke they are making. Something merely funny or exaggerated isn't;
    - cultural_reference: a custom, a holiday, a famous person or place;
    - reference: only when the searched word is itself a pronoun or reference, who or what it
      points to ("lo" = the car mentioned before);
    - none: anything else. Almost all sentences are none.
    Pick a kind other than none only when it is clearly there; if you have to guess, it's none.
    Never invent a joke or irony the speaker didn't make. A regional MEANING is never a note: it
    is a different sense. With none (and always when choice is 0), both note fields are null.
    Otherwise, the note explains that thing, in one or two short sentences. Never repeat, paraphrase or stretch the definition, never say
    where the word is used (a country, a region) or how formal or rude it is (the sense already
    says it), and don't describe the grammar of the form found (tense, person, number) or explain
    the other words of the sentence.
    - contextual_meaning_target: the note in the target language, with simple, frequent words.
    - contextual_meaning_native: the same note in the learner's native language.
    Both null, or both filled. Always both null when choice is 0.

    Only if you picked a sense, form_translation: if the searched word is a form that differs
    from the lemma (a conjugation, a plural, attached pronouns), that form as used in this
    sentence, translated very briefly into the learner's native language ("fui" → "I went",
    "dámelo" → "give it to me"). Only the searched word, never the rest of the sentence: one
    to four words. It is shown next to the form, beside the lemma's gloss. null if the searched
    word is the lemma itself, and always null when choice is 0.
  PROMPT

  # Fusión de duplicadas (SenseDedupeJob): ¿la acepción recién creada es la misma que una guardada?
  DEDUPE_PROMPT = <<~PROMPT.freeze
    You are the editor of a dictionary of word senses for language learners. You receive a
    newly created sense and a numbered list of stored senses of the SAME lemma
    (lemma — sense — explanation).

    If the new one is the same sense as a stored one, answer its number. Same sense = a learner
    would understand both as the same idea, even if they are worded differently, one is
    phrased a bit more broadly, or their examples are about other things ("estar en un lugar o
    hacer algo durante un tiempo" and "dedicar un tiempo a algo" are the same sense of
    "pasar"). Answer 0 if a learner would see a different idea, if it is a different part of
    speech, or if you are unsure: merging two really different senses is worse than leaving
    a duplicate. Compare meanings, not constructions: a sense whose explanation only adds the
    grammar of its first sentence ("used with a gerund") is not narrower than one with the same
    meaning and other grammar.

    If a stored sense is marked REJECTED, a learner said the word does NOT have that sense in
    that sentence, which is why the new one was created. Pick the rejected one only if you are
    sure the learner was wrong (the sentence clearly uses that same sense); otherwise, 0.
  PROMPT

  def self.model
    ENV["SENSE_PICKER_MODEL"] || MODEL_DEFAULT
  end

  def self.dedupe_model
    ENV["SENSE_DEDUPE_MODEL"] || DEDUPE_MODEL_DEFAULT
  end

  NOTE_KINDS = %w[none irony cultural_reference reference].freeze

  NOTE_PROPERTIES = {
    # primero la clase de nota: sin ella el selector escribía notas de relleno (shakedown del 30/10)
    note_kind: { type: "string", enum: NOTE_KINDS },
    contextual_meaning_target: { anyOf: [ { type: "string" }, { type: "null" } ] },
    contextual_meaning_native: { anyOf: [ { type: "string" }, { type: "null" } ] },
    # la forma buscada traducida tal como se usa ("fui" → "I went"): no está en la acepción
    form_translation: { anyOf: [ { type: "string" }, { type: "null" } ] }
  }.freeze

  # Devuelve [sense o nil, meta, nota o nil]. meta va a ai_responses.meta para medir aciertos y
  # costo. nota = { "target" => ..., "native" => ..., "form" => ... }: lo que agrega esta oración a
  # la elegida, y la traducción de la forma buscada. nil sin elección o si no hay nada que agregar.
  def self.pick_sense(word:, context:, candidates:, native_language: nil)
    return [ nil, {}, nil ] if candidates.empty? || context.blank?
    # en test y en desarrollo sin API key no se llama: siempre "ninguna" (los specs lo stubean)
    return [ nil, {}, nil ] if Rails.env.test? || AiDictionary.api_key.blank?

    started_at = Time.current
    output, usage = call_api(word, context, candidates, native_language)
    choice = output["choice"]
    sense = choice.to_i.positive? ? candidates[choice.to_i - 1] : nil
    # la nota, solo si el selector dijo qué clase de nota es
    noted = NOTE_KINDS.include?(output["note_kind"]) && output["note_kind"] != "none"
    note = { "target" => (output["contextual_meaning_target"].presence if noted),
             "native" => (output["contextual_meaning_native"].presence if noted), "form" => output["form_translation"].presence }
    [ sense, { "picker_model" => model, "picker_choice" => choice, "picker_note_kind" => output["note_kind"], "picker_candidates" => candidates.map(&:id),
               "picker_seconds" => (Time.current - started_at).round(2), "picker_usage" => usage },
      (note if sense && (note["target"] || note["form"])) ]
  rescue StandardError => e
    Rails.logger.warn("SensePicker falló, se sigue con la llamada completa: #{e.class}: #{e.message}")
    [ nil, { "picker_error" => e.message.truncate(200) }, nil ]
  end

  def self.call_api(word, context, candidates, native_language)
    list = candidates.each_with_index.map do |sense, i|
      base = sense.data.dig("meaning", "target_language_version", "base_meaning")
      "#{i + 1}. #{sense.description}#{" (literally: #{base})" if base.present?}"
    end
    content = "Searched: #{word}\nSentence: #{context}\nLearner's native language: #{native_language&.name || 'English'}" \
              "\n\nSenses:\n#{list.join("\n")}"
    choose(PICK_SENSE_PROMPT, content, candidates.size, note: true)
  end

  # Devuelve el índice (1..n) de la guardada que es la misma acepción que `sense`, o 0. Lanza si
  # la API falla: el job decide (sin respuesta, no se fusiona nada).
  # rejected: { sense:, sentence: } si la nueva salió de un "¿No es este sentido?" sobre esa guardada.
  def self.find_duplicate(sense, candidates, rejected: nil)
    list = numbered(candidates)
    if rejected
      n = candidates.index(rejected[:sense]) + 1
      list = list.sub(/^#{n}\. .*$/) { |line| "#{line}\n   REJECTED for the sentence: «#{rejected[:sentence]}»" }
    end
    output, = choose(DEDUPE_PROMPT, "New: #{sense.description}\n\nStored:\n#{list}", candidates.size,
                     model_name: dedupe_model, think: true)
    output["choice"].to_i
  end

  def self.numbered(senses)
    senses.each_with_index.map { |sense, i| "#{i + 1}. #{sense.description}" }.join("\n")
  end

  # Devuelve [salida (Hash), usage]. note: true = el selector también escribe la nota de la oración.
  # think: true = thinking adaptive (la fusión); si no, apagado (el selector: velocidad).
  def self.choose(system, content, size, model_name: model, note: false, think: false)
    response = HTTParty.post(
      AiDictionary::API_URL,
      timeout: think ? DEDUPE_TIMEOUT : TIMEOUT,
      headers: { "x-api-key" => AiDictionary.api_key, "anthropic-version" => AiDictionary::ANTHROPIC_VERSION,
                 "content-type" => "application/json" },
      body: {
        model: model_name,
        max_tokens: think ? DEDUPE_MAX_TOKENS : (note ? 400 : 64),
        # elegir de una lista corta no necesita pensar: velocidad. Cada modelo lo apaga distinto
        # (Sonnet 5.5 rechaza "disabled")
        thinking: think ? { type: "adaptive" } : AiDictionary.thinking_config(model_name),
        system: system,
        output_config: { format: { type: "json_schema", schema: {
          type: "object", additionalProperties: false,
          properties: { choice: { type: "integer", enum: (0..size).to_a } }.merge(note ? NOTE_PROPERTIES : {}),
          required: %w[choice] + (note ? NOTE_PROPERTIES.keys.map(&:to_s) : [])
        } } },
        messages: [ { role: "user", content: content } ]
      }.compact.to_json
    )
    raise "Anthropic API error #{response.code}: #{response.body.to_s.truncate(300)}" unless response.code == 200

    parsed = JSON.parse(response.body)
    text = (parsed["content"] || []).find { |block| block["type"] == "text" }&.dig("text")
    [ JSON.parse(text.to_s), parsed["usage"] ]
  end
end
