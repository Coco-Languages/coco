# Traduce una acepción a otro idioma nativo sin regenerarla: la definición es UNA, en el idioma
# meta; a cada nativo se le traduce lo que depende de él (el gloss, la versión nativa del
# significado y la traducción de los ejemplos). Lo demás (definición en meta, ejemplos, banda,
# registro, región) se copia tal cual. Lo usa CaptureSearch cuando el selector elige una acepción
# que todavía no está en tu idioma. Diseño: coco-hq/docs/diccionario-por-acepciones.md.
class SenseTranslator
  MODEL_DEFAULT = "claude-haiku-5-5".freeze
  TIMEOUT = 8 # en el camino de la búsqueda: si se cuelga, mejor la llamada completa ya
  MAX_TOKENS = 2_000

  SYSTEM_PROMPT = <<~PROMPT.freeze
    You are the translator of a dictionary for language learners. You receive a sense already
    written in the target language (the word, its short hint, its meaning, its register and
    region, and example sentences) and the learner's native language. Sometimes you also get
    how it came out in another language (reference_translation): use it only as a reference
    for the nuance, don't translate it.
    Translate it into the native language, keeping the register (a vulgar or slang word is
    translated with an equally vulgar or colloquial equivalent, not a neutral one):

    - gloss_translation: ONLY the equivalent of the word in this sense, very short (e.g. for
      "llevar" in the sense "transportar a otro lugar": "carry, take"). Never repeat the
      target-language word.
    - primary_meaning: the meaning, faithfully translated into the native language. Same
      content, nothing added or removed.
    - most_common_meaning: the same for the word's most common meaning, if you receive one;
      null if you don't.
    - example_translations: the natural translation of each example sentence, in the same
      order and the same number as you receive them.
  PROMPT

  OUTPUT_SCHEMA = {
    type: "object", additionalProperties: false,
    properties: {
      gloss_translation: { type: "string" },
      primary_meaning: { type: "string" },
      most_common_meaning: { anyOf: [ { type: "string" }, { type: "null" } ] },
      example_translations: { type: "array", items: { type: "string" } }
    },
    required: %w[gloss_translation primary_meaning most_common_meaning example_translations]
  }.freeze

  def self.model
    ENV["SENSE_TRANSLATOR_MODEL"] || MODEL_DEFAULT
  end

  # Devuelve [data, meta]: data es la respuesta de la acepción en ese nativo (misma forma que la
  # del AI Dictionary). Lanza si la API falla: CaptureSearch sigue con la llamada completa.
  def self.translate(sense, native_language)
    source = sense.data
    target = source.dig("meaning", "target_language_version") || {}
    examples = Array(target["example_sentences"])
    if Rails.env.test? || AiDictionary.api_key.blank?
      return [ merge(source, fake(source, native_language, examples)), { "translator_model" => "test" } ]
    end

    started_at = Time.current
    output, usage = call_api(sense, native_language, target, examples)
    raise "SenseTranslator: #{examples.size} ejemplos, #{output['example_translations'].size} traducciones" if output["example_translations"].size != examples.size

    [ merge(source, output), { "translator_model" => model, "translator_seconds" => (Time.current - started_at).round(2),
                               "translator_usage" => usage } ]
  end

  def self.call_api(sense, native_language, target, examples)
    content = {
      word: sense.lemma_text, target_language: sense.language.name, native_language: native_language&.name || "inglés",
      disambiguator: sense.data.dig("short_gloss", "disambiguator"), primary_meaning: target["primary_meaning"],
      most_common_meaning: target["most_common_meaning"], register: sense.data["register"], region: sense.data["region"],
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
        thinking: { type: "disabled" }, # traducir no necesita pensar: velocidad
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

  # Cómo quedó en el nativo con que nació la acepción: el gloss y el significado (el matiz).
  def self.reference(sense)
    translation = sense.translations.order(:id).first
    return nil if translation.nil?

    { language: translation.native_language&.name, gloss: translation.data.dig("short_gloss", "translation"),
      meaning: translation.data.dig("meaning", "native_language_version", "primary_meaning") }.compact.presence
  end

  # La respuesta original con lo que depende del nativo reemplazado por la traducción. Lo que
  # explicaba la oración original (contextual_meaning) nunca está: la acepción se guarda sin eso.
  def self.merge(source, output)
    data = source.deep_dup
    data["short_gloss"] = (data["short_gloss"] || {}).merge("translation" => output["gloss_translation"])
    target = data.dig("meaning", "target_language_version")
    return data if target.nil?

    target["example_sentences"] = Array(target["example_sentences"]).each_with_index.map do |example, i|
      example.merge("translation" => output["example_translations"][i])
    end
    data["meaning"]["native_language_version"] = {
      "primary_meaning" => output["primary_meaning"], "most_common_meaning" => output["most_common_meaning"],
      "contextual_meaning" => nil,
      "commonality" => target["commonality"], "example_sentences" => target["example_sentences"].map(&:dup)
    }
    data
  end

  # en test y en desarrollo sin API key: una traducción enlatada, para poder probar el flujo gratis
  def self.fake(source, native_language, examples)
    code = native_language&.code || "?"
    { "gloss_translation" => "[#{code}] #{source.dig('short_gloss', 'translation')}",
      "primary_meaning" => "[#{code}] #{source.dig('meaning', 'target_language_version', 'primary_meaning')}",
      "most_common_meaning" => source.dig("meaning", "target_language_version", "most_common_meaning")&.then { |m| "[#{code}] #{m}" },
      "example_translations" => examples.map { |example| "[#{code}] #{example['sentence']}" } }
  end

  private_class_method :call_api, :reference, :merge, :fake
end
