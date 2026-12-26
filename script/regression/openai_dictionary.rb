# El mismo AI Dictionary (AiDictionary.system_prompt + OUTPUT_SCHEMA) contra un modelo de OpenAI,
# solo para comparar en script/regression/compare.rb. La app no lo usa.
# API Responses de OpenAI con structured outputs (strict) y streaming, como la app con Claude:
# head_seconds = cuándo está completa la cabeza (AiDictionary.parse_head, el mismo criterio).
# Devuelve un AiDictionary::Result con la forma de AiDictionary.lookup: data y meta (model, seconds,
# head_seconds, usage; usage.output_tokens incluye el razonamiento, que se cobra igual).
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

  # effort: nil = lo que el modelo use por defecto; si no, el que acepte (gpt-6.1-sol: desde low)
  def self.lookup(model:, word_or_phrase:, context_sentence:, target_language:, native_language:, mode_hint: nil, effort: nil)
    user_message = AiDictionary.user_message(word_or_phrase: word_or_phrase, context_sentence: context_sentence,
                                             target_language: target_language, native_language: native_language, mode_hint: mode_hint)

    body = {
      model: model,
      instructions: AiDictionary.system_prompt,
      input: user_message,
      stream: true,
      reasoning: (effort ? { effort: effort } : nil),
      text: { format: { type: "json_schema", name: "ai_dictionary", strict: true,
                        schema: strict_schema(AiDictionary::OUTPUT_SCHEMA) } }
    }.compact

    started_at = Time.current
    text = +""
    pending = +""
    error_body = +""
    head_seconds = nil
    final = nil

    response = HTTParty.post(API_URL, timeout: TIMEOUT, body: body.to_json, stream_body: true,
                                      headers: { "Authorization" => "Bearer #{api_key}", "Content-Type" => "application/json",
                                                 "Accept-Encoding" => "identity" }) do |fragment|
      next error_body << fragment unless fragment.code == 200

      pending << fragment.to_s.gsub("\r\n", "\n")
      while (cut = pending.index("\n\n"))
        event = pending.slice!(0, cut + 2)
        data = event.lines.find { |line| line.start_with?("data:") }&.delete_prefix("data:")&.strip
        next if data.blank? || data == "[DONE]"

        payload = JSON.parse(data)
        case payload["type"]
        when "response.output_text.delta"
          text << payload["delta"].to_s
          head_seconds ||= (Time.current - started_at).round(2) if AiDictionary.parse_head(text)
        when "response.refusal.delta", "response.refusal.done"
          raise AiDictionary::Error, "OpenAI se negó: #{data[0, 300]}"
        when "response.completed", "response.incomplete"
          final = payload["response"]
        when "response.failed", "error"
          raise AiDictionary::Error, "OpenAI API error (stream): #{data[0, 500]}"
        end
      end
    end
    raise AiDictionary::Error, "OpenAI API error #{response.code}: #{error_body[0, 500]}" unless response.code == 200
    raise AiDictionary::Error, "Respuesta incompleta: #{final.to_json[0, 300]}" if final&.dig("status") == "incomplete"
    raise AiDictionary::Error, "Respuesta sin texto" if text.blank?

    data, _loose = AiDictionary.rank_options(JSON.parse(text))
    AiDictionary::Result.new(
      AiText.repair(data, languages: [ target_language, native_language ]),
      { "model" => final&.dig("model") || model, "seconds" => (Time.current - started_at).round(2),
        "head_seconds" => head_seconds, "usage" => final&.dig("usage") }
    )
  end
end
