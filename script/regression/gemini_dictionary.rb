# El mismo AI Dictionary (AiDictionary.system_prompt + OUTPUT_SCHEMA) contra Gemini, solo para comparar en
# script/regression/compare.rb. La app no lo usa. Como openai_dictionary.rb: mismo prompt, mismo schema,
# streaming, el mismo arreglo del texto que la app, y devuelve un AiDictionary::Result con data y meta. La respuesta
# vacía se repite en comparison.rb (app_policy), como AiDictionary.lookup.
#
# API de Gemini (generateContent, ai.google.dev, verificado el 31/12/2026):
# - streamGenerateContent?alt=sse, clave en la cabecera x-goog-api-key (GEMINI_API_KEY).
# - Structured output con responseMimeType application/json + responseJsonSchema (JSON Schema tal cual, el
#   mismo OUTPUT_SCHEMA de Claude; Gemini no pide `type` junto a `enum` como OpenAI strict).
# - thinkingConfig.thinkingLevel: gemini-helium acepta MINIMAL, LOW, MEDIUM, HIGH (por defecto) y XHIGH; no
#   se apaga. Los tokens de pensamiento vienen en usageMetadata.thoughtsTokenCount y se cobran como salida.
# - Sin temperature/top_p/top_k (Helium los ignora o da 400). maxOutputTokens 65.536, el tope por llamada:
#   el pensamiento cuenta dentro, así no corta el JSON.
# - Caché implícita sola (desde 4.096 tokens; el prompt tiene ~11k): usageMetadata.cachedContentTokenCount,
#   dentro de promptTokenCount. No hay escritura de caché que cobrar.
module GeminiDictionary
  API_BASE = ENV.fetch("GEMINI_API_URL", "https://generativelanguage.googleapis.com/v1beta/models").freeze
  TIMEOUT = 180
  MAX_OUTPUT_TOKENS = 65_536

  def self.api_key = ENV["GEMINI_API_KEY"]

  # effort: low, medium, high... (el enum de la API va en mayúsculas); nil = el del modelo (high en Helium)
  def self.lookup(model:, word_or_phrase:, context_sentence:, target_language:, native_language:, mode_hint: nil, effort: nil)
    user_message = AiDictionary.user_message(word_or_phrase: word_or_phrase, context_sentence: context_sentence,
                                             target_language: target_language, native_language: native_language, mode_hint: mode_hint)
    body = {
      systemInstruction: { parts: [ { text: AiDictionary.system_prompt } ] },
      contents: [ { role: "user", parts: [ { text: user_message } ] } ],
      generationConfig: {
        responseMimeType: "application/json",
        responseJsonSchema: AiDictionary::OUTPUT_SCHEMA,
        maxOutputTokens: MAX_OUTPUT_TOKENS,
        thinkingConfig: (effort ? { thinkingLevel: effort.upcase } : nil)
      }.compact
    }

    started_at = Time.current
    text = +""
    pending = +""
    error_body = +""
    head = nil
    head_seconds = nil
    first_option_seconds = nil
    last = {}
    finish = nil

    url = "#{API_BASE}/#{model}:streamGenerateContent?alt=sse"
    response = HTTParty.post(url, timeout: TIMEOUT, body: body.to_json, stream_body: true,
                                  headers: { "x-goog-api-key" => api_key.to_s, "Content-Type" => "application/json",
                                             "Accept-Encoding" => "identity" }) do |fragment|
      next error_body << fragment.to_s unless fragment.code == 200

      pending << fragment.to_s.gsub("\r\n", "\n")
      while (cut = pending.index("\n\n"))
        event = pending.slice!(0, cut + 2)
        data = event.lines.find { |line| line.start_with?("data:") }&.delete_prefix("data:")&.strip
        next if data.blank?

        chunk = JSON.parse(data)
        raise AiDictionary::Error, "Gemini bloqueó el prompt: #{chunk.dig('promptFeedback', 'blockReason')}" if chunk.dig("promptFeedback", "blockReason")

        last["usageMetadata"] = chunk["usageMetadata"] if chunk["usageMetadata"]
        last["modelVersion"] = chunk["modelVersion"] if chunk["modelVersion"]
        last["responseId"] = chunk["responseId"] if chunk["responseId"]
        candidate = chunk.dig("candidates", 0) || {}
        finish = candidate["finishReason"] if candidate["finishReason"]
        # las partes de pensamiento (thought: true) no son la respuesta
        Array(candidate.dig("content", "parts")).each { |part| text << part["text"].to_s unless part["thought"] }

        if head.nil?
          next if (head = AiDictionary.parse_head(text)).nil?

          head_seconds = (Time.current - started_at).round(2)
        end
        # «¿cómo digo?»: lo primero útil es la primera opción que encaja del todo, como en AiDictionary.post_streaming
        if head["detected_case"] == "native_language" && first_option_seconds.nil? &&
           AiDictionary.partial_options(text).any? { |option| option["fit"] == "exact" }
          first_option_seconds = (Time.current - started_at).round(2)
        end
      end
    end
    raise AiDictionary::Error, "Gemini API error #{response.code}: #{error_body[0, 500]}" unless response.code == 200
    if finish && finish != "STOP" # cortada o bloqueada: se pagó igual, y bin/compare lo cuenta
      raise AiDictionary::Error.new("Respuesta incompleta (finishReason #{finish})").tap { |e| e.usages = [ last["usageMetadata"] ].compact }
    end
    raise AiDictionary::Error, "Respuesta sin texto" if text.blank?

    data, _loose = AiDictionary.rank_options(JSON.parse(text))
    data = {} unless data.is_a?(Hash) # como la app: un JSON que no es objeto es una respuesta vacía, y se repite
    AiDictionary::Result.new(
      # lo mismo que hace la app con la respuesta de Claude (AiDictionary.ask)
      AiDictionary.without_untranslated_form(AiText.repair(data, languages: [ target_language, native_language ]), context_sentence),
      { "model" => last["modelVersion"] || model, "seconds" => (Time.current - started_at).round(2),
        "head_seconds" => head_seconds, "first_option_seconds" => first_option_seconds,
        "stop_reason" => finish, "reasoning_effort" => effort, "response_id" => last["responseId"],
        "usage" => last["usageMetadata"] }.compact
    )
  end
end
