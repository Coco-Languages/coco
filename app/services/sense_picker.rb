# El selector barato del diccionario por acepciones: ¿alguna de las acepciones guardadas es el
# sentido de esta palabra en esta oración? Si sí, se reusa (rápido y gratis); si no, la llamada
# completa del AI Dictionary crea una acepción nueva. Diseño: coco-hq/docs/diccionario-por-acepciones.md.
#
# Nunca rompe la búsqueda: cualquier error (API, timeout, JSON) cuenta como "ninguna" y se sigue
# con la llamada completa.
class SensePicker
  MODEL_DEFAULT = "claude-haiku-5-5".freeze
  # la fusión corre en segundo plano (nadie espera): vale un modelo más fino, porque fusionar dos
  # sentidos distintos es el error caro
  DEDUPE_MODEL_DEFAULT = "claude-sonnet-5-5".freeze
  TIMEOUT = 8

  SYSTEM_PROMPT = <<~PROMPT.freeze
    Eres el índice de un diccionario de acepciones para estudiantes de idiomas. Recibes una
    palabra o frase buscada, la oración donde apareció y una lista numerada de acepciones ya
    guardadas (lema — sentido — explicación). Las acepciones están por lema: la palabra buscada
    puede venir conjugada o en plural ("corriste" → "correr").

    Elige la acepción que corresponde EXACTAMENTE al sentido con que se usa la palabra en esa
    oración. Si la palabra forma parte de una locución presente en la oración (ej. "onda" en
    "¿qué onda?") y hay una acepción de esa locución, elige la de la locución.

    Responde 0 si ninguna corresponde exactamente: otro sentido, otra categoría gramatical, un
    sentido parecido pero distinto, o si dudas. Elegir mal es mucho peor que responder 0: con 0
    se genera una definición nueva; con una elección equivocada el estudiante aprende un
    significado que no es.
  PROMPT

  # Fusión de duplicadas (SenseDedupeJob): ¿la acepción recién creada es la misma que una guardada?
  DEDUPE_PROMPT = <<~PROMPT.freeze
    Eres el editor de un diccionario de acepciones para estudiantes de idiomas. Recibes una
    acepción recién creada y una lista numerada de acepciones ya guardadas del MISMO lema
    (lema — sentido — explicación).

    Si la nueva es EXACTAMENTE el mismo sentido que una guardada (dicho con otras palabras),
    responde su número. Responde 0 si es un sentido distinto, más amplio, más estrecho, de otra
    categoría gramatical, o si dudas: fusionar dos sentidos distintos es mucho peor que dejar un
    duplicado.

    Si una guardada viene marcada como RECHAZADA, un estudiante dijo que en esa oración la
    palabra NO tiene ese sentido, y por eso se creó la nueva. Elige la rechazada solo si estás
    seguro de que el estudiante se equivocó (la oración usa claramente ese mismo sentido); si
    no, 0.
  PROMPT

  def self.model
    ENV["SENSE_PICKER_MODEL"] || MODEL_DEFAULT
  end

  def self.dedupe_model
    ENV["SENSE_DEDUPE_MODEL"] || DEDUPE_MODEL_DEFAULT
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
    choose(SYSTEM_PROMPT, "Buscado: #{word}\nOración: #{context}\n\nAcepciones:\n#{numbered(candidates)}", candidates.size)
  end

  # Devuelve el índice (1..n) de la guardada que es la misma acepción que `sense`, o 0. Lanza si
  # la API falla: el job decide (sin respuesta, no se fusiona nada).
  # rejected: { sense:, sentence: } si la nueva salió de un "¿No es este sentido?" sobre esa guardada.
  def self.same_sense(sense, candidates, rejected: nil)
    list = numbered(candidates)
    if rejected
      n = candidates.index(rejected[:sense]) + 1
      list = list.sub(/^#{n}\. .*$/) { |line| "#{line}\n   RECHAZADA para la oración: «#{rejected[:sentence]}»" }
    end
    choice, = choose(DEDUPE_PROMPT, "Nueva: #{sense.description}\n\nGuardadas:\n#{list}", candidates.size,
                     model_name: dedupe_model)
    choice.to_i
  end

  def self.numbered(senses)
    senses.each_with_index.map { |sense, i| "#{i + 1}. #{sense.description}" }.join("\n")
  end

  def self.choose(system, content, size, model_name: model)
    response = HTTParty.post(
      AiDictionary::API_URL,
      timeout: TIMEOUT,
      headers: { "x-api-key" => AiDictionary.api_key, "anthropic-version" => AiDictionary::ANTHROPIC_VERSION,
                 "content-type" => "application/json" },
      body: {
        model: model_name,
        max_tokens: 64,
        thinking: { type: "disabled" }, # elegir de una lista corta no necesita pensar: velocidad
        system: system,
        output_config: { format: { type: "json_schema", schema: {
          type: "object", additionalProperties: false,
          properties: { choice: { type: "integer", enum: (0..size).to_a } },
          required: %w[choice]
        } } },
        messages: [ { role: "user", content: content } ]
      }.to_json
    )
    raise "Anthropic API error #{response.code}: #{response.body.to_s.truncate(300)}" unless response.code == 200

    parsed = JSON.parse(response.body)
    text = (parsed["content"] || []).find { |block| block["type"] == "text" }&.dig("text")
    [ JSON.parse(text.to_s)["choice"], parsed["usage"] ]
  end
end
