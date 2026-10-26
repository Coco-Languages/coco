# El selector barato del diccionario por acepciones: ¿alguna de las acepciones guardadas es el
# sentido de esta palabra en esta oración? Si sí, se reusa (rápido y gratis); si no, la llamada
# completa del AI Dictionary crea una acepción nueva. Diseño: coco-hq/docs/diccionario-por-acepciones.md.
#
# Nunca rompe la búsqueda: cualquier error (API, timeout, JSON) cuenta como "ninguna" y se sigue
# con la llamada completa.
class SensePicker
  MODEL_DEFAULT = "claude-haiku-5-5".freeze
  TIMEOUT = 8

  SYSTEM_PROMPT = <<~PROMPT.freeze
    Eres el índice de un diccionario de acepciones para estudiantes de idiomas. Recibes una
    palabra o frase buscada, la oración donde apareció y una lista numerada de acepciones ya
    guardadas (unidad — sentido — explicación).

    Elige la acepción que corresponde EXACTAMENTE al sentido con que se usa la palabra en esa
    oración. Si la palabra forma parte de una locución presente en la oración (ej. "onda" en
    "¿qué onda?") y hay una acepción de esa locución, elige la de la locución.

    Responde 0 si ninguna corresponde exactamente: otro sentido, otra categoría gramatical, un
    sentido parecido pero distinto, o si dudas. Elegir mal es mucho peor que responder 0: con 0
    se genera una definición nueva; con una elección equivocada el estudiante aprende un
    significado que no es.
  PROMPT

  def self.model
    ENV["SENSE_PICKER_MODEL"] || MODEL_DEFAULT
  end

  # Devuelve [sense o nil, meta]. meta va a ai_responses.meta para medir aciertos y costo.
  def self.pick(word:, context:, candidates:)
    return [ nil, {} ] if candidates.empty? || context.blank?
    # en test y en desarrollo sin API key no se llama: siempre "ninguna" (los specs lo stubean)
    return [ nil, {} ] if Rails.env.test? || AiDictionary.api_key.blank?

    started_at = Time.current
    choice, usage = call_api(word, context, candidates)
    sense = choice.to_i.positive? ? candidates[choice.to_i - 1] : nil
    [ sense, { "picker_model" => model, "picker_choice" => choice, "picker_candidates" => candidates.map(&:id),
               "picker_seconds" => (Time.current - started_at).round(2), "picker_usage" => usage } ]
  rescue StandardError => e
    Rails.logger.warn("SensePicker falló, se sigue con la llamada completa: #{e.class}: #{e.message}")
    [ nil, { "picker_error" => e.message.truncate(200) } ]
  end

  def self.call_api(word, context, candidates)
    list = candidates.each_with_index.map { |sense, i| "#{i + 1}. #{sense.description}" }.join("\n")
    response = HTTParty.post(
      AiDictionary::API_URL,
      timeout: TIMEOUT,
      headers: { "x-api-key" => AiDictionary.api_key, "anthropic-version" => AiDictionary::ANTHROPIC_VERSION,
                 "content-type" => "application/json" },
      body: {
        model: model,
        max_tokens: 64,
        thinking: { type: "disabled" }, # elegir de una lista corta no necesita pensar: velocidad
        system: SYSTEM_PROMPT,
        output_config: { format: { type: "json_schema", schema: {
          type: "object", additionalProperties: false,
          properties: { choice: { type: "integer", enum: (0..candidates.size).to_a } },
          required: %w[choice]
        } } },
        messages: [ { role: "user", content: "Buscado: #{word}\nOración: #{context}\n\nAcepciones:\n#{list}" } ]
      }.to_json
    )
    raise "Anthropic API error #{response.code}: #{response.body.to_s.truncate(300)}" unless response.code == 200

    parsed = JSON.parse(response.body)
    text = (parsed["content"] || []).find { |block| block["type"] == "text" }&.dig("text")
    [ JSON.parse(text.to_s)["choice"], parsed["usage"] ]
  end
end
