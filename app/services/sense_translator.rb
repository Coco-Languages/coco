# Traduce una acepción a otro idioma nativo sin regenerarla: la definición es UNA, en el idioma
# meta; a cada nativo se le traduce lo que depende de él (el gloss, la versión nativa del
# significado y la traducción de los ejemplos). Lo demás (definición en meta, ejemplos, banda,
# registro, región) se copia tal cual. Lo usa DictionaryLookup cuando el selector elige una acepción
# que todavía no está en tu idioma. Diseño: coco-hq/docs/diccionario-por-acepciones.md.
class SenseTranslator
  MODEL_DEFAULT = "claude-haiku-5-5".freeze
  TIMEOUT = 8 # en el camino de la búsqueda: si se cuelga, mejor la llamada completa ya
  MAX_TOKENS = 2_000

  SYSTEM_PROMPT = <<~PROMPT.freeze
    You are the translator of a dictionary for language learners. You receive a sense already
    written in the target language (the word, its short hint, its meaning, its register and
    region, and example sentences) and the learner's native language. Sometimes you also get
    how it came out in another language (reference_translation): use the reference_translation 
    only as a reference for the nuance, don't translate it.
    Translate the sense into the native language, keeping the register (a vulgar or slang word
    is translated with an equally vulgar or colloquial equivalent, not a neutral one), but with
    words understood across the whole native language: no slang from just one country or
    region (not Australian or Scottish slang for an English speaker). If no widely understood
    word has the same register, use the closest widely understood one:

    - gloss_translation: ONLY the equivalent of the word in this sense, very short (e.g. for
      "llevar" in the sense "transportar a otro lugar": "carry, take"). Never repeat the
      target-language word.
    - primary_meaning: the meaning, faithfully translated into the native language. Same
      content, nothing added or removed.
    - base_meaning and base_connection: the literal meaning behind this sense and how it
      connects, translated the same way as primary_meaning (faithfully, nothing added or
      removed). Translate each one you receive; null for each one you don't receive.
    - example_translations: the natural translation of each example sentence, in the same
      order and the same number as you receive them.
  PROMPT
  PROMPT_FINGERPRINT = Digest::SHA256.hexdigest(SYSTEM_PROMPT)[0, 12].freeze # la versión, para ai_responses.meta

  OUTPUT_SCHEMA = {
    type: "object", additionalProperties: false,
    properties: {
      gloss_translation: { type: "string" },
      primary_meaning: { type: "string" },
      base_meaning: { anyOf: [ { type: "string" }, { type: "null" } ] },
      base_connection: { anyOf: [ { type: "string" }, { type: "null" } ] },
      example_translations: { type: "array", items: { type: "string" } }
    },
    required: %w[gloss_translation primary_meaning base_meaning base_connection example_translations]
  }.freeze

  def self.model
    ENV["SENSE_TRANSLATOR_MODEL"] || MODEL_DEFAULT
  end

  # Devuelve [data, meta]: data es la parte de ese nativo (la forma de Sense.native_part), lista
  # para Sense#translate!. Lanza si la API falla: DictionaryLookup sigue con la llamada completa.
  def self.translate(sense, native_language)
    source = sense.data
    target = source.dig("meaning", "target_language_version") || {}
    examples = Array(target["example_sentences"])
    if Rails.env.test? || AiDictionary.api_key.blank?
      return [ fake(source, native_language, examples), { "translator_model" => "test" } ]
    end

    started_at = Time.current
    output, usage = call_api(sense, native_language, target, examples)
    raise "SenseTranslator: #{examples.size} ejemplos, #{output['example_translations'].size} traducciones" if output["example_translations"].size != examples.size

    [ output.slice(*OUTPUT_SCHEMA[:required]),
      { "translator_model" => model, "translator_seconds" => (Time.current - started_at).round(2), "translator_usage" => usage } ]
  end

  # La traducción guardada de esta acepción a ese nativo; si no hay, la traduce y la guarda. Es la ÚNICA
  # forma de agregarle un nativo a una acepción que ya existe: example_translations va por posición con
  # los ejemplos de ESTA acepción, así que lo que vino en otra respuesta (o de otra acepción que se
  # fusiona) traduce otras oraciones. Devuelve la meta (vacía si ya estaba). Lanza si la API falla o si
  # la acepción cambió mientras se traducía: mejor sin traducción que con una de otro texto.
  def self.ensure!(sense, native_language)
    return {} if sense.translation_for(native_language)

    source = sense.data
    data, meta = translate(sense, native_language)
    sense.with_lock do
      raise "SenseTranslator: la acepción #{sense.id} cambió mientras se traducía" if sense.data != source

      sense.translate!(native_language, data)
    end
    meta.merge("translator_prompt" => PROMPT_FINGERPRINT)
  end

  def self.call_api(sense, native_language, target, examples)
    content = {
      word: sense.lemma_text, target_language: sense.language.name, native_language: native_language&.name || "inglés",
      disambiguator: sense.data.dig("short_gloss", "disambiguator"), primary_meaning: target["primary_meaning"],
      base_meaning: target["base_meaning"], base_connection: target["base_connection"], register: sense.data["register"], region: sense.data["region"],
      example_sentences: examples.map { |example| example["sentence"] },
      reference_translation: reference(sense)
    }.compact.to_json
    response = HTTParty.post(
      AiDictionary::API_URL,
      timeout: TIMEOUT,
      headers: { "x-api-key" => AiDictionary.api_key, "anthropic-version" => AiDictionary::ANTHROPIC_VERSION,
                 "content-type" => "application/json" },
      body: {
        model: model, max_tokens: MAX_TOKENS,
        thinking: AiDictionary.thinking_config(model), # traducir no necesita pensar: velocidad
        system: SYSTEM_PROMPT,
        output_config: { format: { type: "json_schema", schema: OUTPUT_SCHEMA } },
        messages: [ { role: "user", content: content } ]
      }.compact.to_json
    )
    raise "Anthropic API error #{response.code}: #{response.body.to_s.truncate(300)}" unless response.code == 200

    parsed = JSON.parse(response.body)
    text = (parsed["content"] || []).find { |block| block["type"] == "text" }&.dig("text")
    [ AiText.repair(JSON.parse(text.to_s), languages: [ sense.language.name, native_language&.name ].compact), parsed["usage"] ]
  end

  # Cómo quedó en el nativo con que nació la acepción: el gloss y el significado (el matiz).
  def self.reference(sense)
    translation = sense.translations.order(:id).first
    return nil if translation.nil?

    { language: translation.native_language&.name, gloss: translation.data["gloss_translation"],
      meaning: translation.data["primary_meaning"] }.compact.presence
  end

  # en test y en desarrollo sin API key: una traducción enlatada, para poder probar el flujo gratis
  def self.fake(source, native_language, examples)
    code = native_language&.code || "?"
    { "gloss_translation" => "[#{code}] #{source.dig('short_gloss', 'disambiguator')}",
      "primary_meaning" => "[#{code}] #{source.dig('meaning', 'target_language_version', 'primary_meaning')}",
      "base_meaning" => source.dig("meaning", "target_language_version", "base_meaning")&.then { |m| "[#{code}] #{m}" },
      "base_connection" => source.dig("meaning", "target_language_version", "base_connection")&.then { |m| "[#{code}] #{m}" },
      "example_translations" => examples.map { |example| "[#{code}] #{example['sentence']}" } }
  end

  private_class_method :call_api, :reference, :fake
end
