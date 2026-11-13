# El mismo AI Dictionary (SYSTEM_PROMPT + OUTPUT_SCHEMA de AiDictionary) contra un modelo de OpenAI,
# solo para comparar en script/regression/compare.rb. La app no lo usa.
# API Responses de OpenAI con structured outputs (strict). Devuelve un AiDictionary::Result con la
# misma forma que AiDictionary.lookup: data (el JSON) y meta (model, seconds, usage).
module OpenAiDictionary
  API_URL = ENV.fetch("OPENAI_API_URL", "https://api.openai.com/v1/responses").freeze
  TIMEOUT = 120

  def self.api_key = ENV["OPENAI_API_KEY"]

  # OpenAI en modo strict pide `type` junto a cada `enum`; el schema de Anthropic no lo lleva.
  def self.strict_schema(node)
    case node
    when Hash
      out = node.transform_values { |v| strict_schema(v) }
      if out.key?(:enum) && !out.key?(:type)
        out[:type] = out[:enum].all?(Integer) ? "integer" : "string"
      end
      out
    when Array then node.map { |v| strict_schema(v) }
    else node
    end
  end

  # effort: nil = lo que el modelo use por defecto; "none"/"minimal"/"low"/"medium"/"high" si lo acepta
  def self.lookup(model:, word_or_phrase:, context_sentence:, target_language:, native_language:, effort: nil)
    user_message = {
      word_or_phrase: word_or_phrase, context_sentence: context_sentence,
      target_language: target_language, native_language: native_language
    }.compact.map { |k, v| "#{k}: #{v}" }.join("\n")

    body = {
      model: model,
      instructions: AiDictionary::SYSTEM_PROMPT,
      input: user_message,
      reasoning: (effort ? { effort: effort } : nil),
      text: { format: { type: "json_schema", name: "ai_dictionary", strict: true,
                        schema: strict_schema(AiDictionary::OUTPUT_SCHEMA) } }
    }.compact

    started_at = Time.current
    response = HTTParty.post(API_URL, timeout: TIMEOUT, body: body.to_json,
                                      headers: { "Authorization" => "Bearer #{api_key}", "Content-Type" => "application/json" })
    raise AiDictionary::Error, "OpenAI API error #{response.code}: #{response.body.to_s[0, 500]}" unless response.code == 200

    parsed = JSON.parse(response.body)
    text = Array(parsed["output"]).select { |item| item["type"] == "message" }
                                  .flat_map { |item| Array(item["content"]) }
                                  .find { |c| c["type"] == "output_text" }&.dig("text")
    refusal = Array(parsed["output"]).flat_map { |item| Array(item["content"]) }.find { |c| c["type"] == "refusal" }
    raise AiDictionary::Error, "OpenAI se negó: #{refusal['refusal']}" if refusal
    raise AiDictionary::Error, "Respuesta sin texto: #{response.body.to_s[0, 500]}" if text.nil?

    data, _dropped = AiDictionary.rank_options(JSON.parse(text))
    AiDictionary::Result.new(
      AiText.repair(data),
      { "model" => parsed["model"] || model, "seconds" => (Time.current - started_at).round(2), "usage" => parsed["usage"] }
    )
  end
end
