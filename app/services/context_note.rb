# La nota "En esta oración" cuando la acepción se reusa (SensePicker la eligió, sin llamada completa):
# lo que ESTA oración agrega a la definición guardada (la forma vista, una ironía, una referencia
# cultural), o nada. Sin esto, solo la oración que creó la acepción tenía nota. Haiku, sin thinking.
#
# Nunca rompe la búsqueda: cualquier error (API, timeout, JSON) = sin nota.
class ContextNote
  MODEL_DEFAULT = "claude-haiku-5-5".freeze
  TIMEOUT = 6 # en el camino de la búsqueda: sin nota es mejor que esperar
  MAX_TOKENS = 400

  SYSTEM_PROMPT = <<~PROMPT.freeze
    You write the "in this sentence" note of a dictionary for language learners. You receive
    the word as the learner found it, the sentence, and the dictionary sense that applies (its
    lemma, short hint, meaning and the word's most common meaning). The sense already explains
    the general meaning; the learner sees it right above your note.

    Write only what THIS sentence adds that the sense doesn't already say:
    - the form found, when it isn't the lemma (tense, person, number: "corriste" → you
      (informal) ran, in the past);
    - irony, exaggeration or a figurative twist;
    - a cultural or regional reference;
    - who or what the word refers to here, when it isn't obvious.
    One or two short sentences. Never repeat or paraphrase the definition. If the sentence adds
    nothing beyond the sense, return null for both fields: most sentences don't need a note.

    - contextual_meaning_target: the note in the target language, with simple, frequent words.
    - contextual_meaning_native: the same note in the learner's native language.
    Both null, or both filled.
  PROMPT

  OUTPUT_SCHEMA = {
    type: "object", additionalProperties: false,
    properties: {
      contextual_meaning_target: { anyOf: [ { type: "string" }, { type: "null" } ] },
      contextual_meaning_native: { anyOf: [ { type: "string" }, { type: "null" } ] }
    },
    required: %w[contextual_meaning_target contextual_meaning_native]
  }.freeze

  def self.model
    ENV["CONTEXT_NOTE_MODEL"] || MODEL_DEFAULT
  end

  # Devuelve [nota o nil, meta]. nota = { "target" => ..., "native" => ... }.
  def self.write(sense:, word:, sentence:, native_language:)
    return [ nil, {} ] if sentence.blank?
    # en test y en desarrollo sin API key no se llama: sin nota (los specs lo stubean)
    return [ nil, {} ] if Rails.env.test? || AiDictionary.api_key.blank?

    started_at = Time.current
    output, usage = call_api(sense, word, sentence, native_language)
    note = { "target" => output["contextual_meaning_target"].presence, "native" => output["contextual_meaning_native"].presence }
    [ (note if note["target"]), { "note_model" => model, "note_seconds" => (Time.current - started_at).round(2), "note_usage" => usage } ]
  rescue StandardError => e
    Rails.logger.warn("ContextNote falló, se sigue sin nota: #{e.class}: #{e.message}")
    [ nil, { "note_error" => e.message.truncate(200) } ]
  end

  def self.call_api(sense, word, sentence, native_language)
    target = sense.data.dig("meaning", "target_language_version") || {}
    content = {
      word: word, sentence: sentence, lemma: sense.lemma_text,
      target_language: sense.language.name, native_language: native_language&.name || "English",
      short_hint: sense.data.dig("short_gloss", "disambiguator"), meaning: target["primary_meaning"],
      most_common_meaning: target["most_common_meaning"]
    }.compact.to_json
    response = HTTParty.post(
      AiDictionary::API_URL,
      timeout: TIMEOUT,
      headers: { "x-api-key" => AiDictionary.api_key, "anthropic-version" => AiDictionary::ANTHROPIC_VERSION,
                 "content-type" => "application/json" },
      body: {
        model: model, max_tokens: MAX_TOKENS,
        thinking: { type: "disabled" }, # una nota corta no necesita pensar: velocidad
        system: SYSTEM_PROMPT,
        output_config: { format: { type: "json_schema", schema: OUTPUT_SCHEMA } },
        messages: [ { role: "user", content: content } ]
      }.to_json
    )
    raise "Anthropic API error #{response.code}: #{response.body.to_s.truncate(300)}" unless response.code == 200

    parsed = JSON.parse(response.body)
    text = (parsed["content"] || []).find { |block| block["type"] == "text" }&.dig("text")
    [ JSON.parse(text.to_s), parsed["usage"] ]
  end

  private_class_method :call_api
end
