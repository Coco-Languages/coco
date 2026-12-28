# La revisión opcional de una carta propia (coco-hq/docs/carta-propia.md › "Qué revisa la IA").
# El estudiante escribe frente, dorso, pista y nota; si marca "Que Coco la revise", un modelo
# barato la mira antes de guardarla. Si ve un problema, devuelve la carta corregida y la razón en
# una frase; el estudiante elige la suya o la de Coco (la carta es suya: ninguna va marcada).
#
# Regla de oro: solo habla si algo de la lista falla; en la duda, la carta está bien. Si sugiere en
# casi todas, la gente deja de leerla.
#
# NUNCA lanza: con cualquier error (API caída, timeout, respuesta rara) la carta se guarda tal cual,
# con el error en meta. No cuenta como revisada (failed?), y a quien la pidió se le dice.
class CardReview
  # "un modelo de IA barato" (Michael, 2026-12-13). Sonnet si Haiku corrige oraciones correctas.
  MODEL_DEFAULT = "claude-haiku-5-5".freeze
  # Quien guarda la carta espera: un reintento como mucho (Michael, 2026-12-15), solo para errores
  # que suelen pasar solos (timeout, conexión, 408/409/429/5xx/529), nunca para una respuesta rara.
  # Peor caso ~16,5 s (2 × 8 s + la pausa); lo normal con Haiku es 1-2 s.
  TIMEOUT = 8
  RETRIES = 1
  RETRY_PAUSE = 0.5
  RETRY_CODES = [ 408, 409, 429 ].freeze # y cualquier 5xx (529 = sobrecarga)
  NETWORK_ERRORS = [ Net::OpenTimeout, Net::ReadTimeout, Timeout::Error, Errno::ECONNRESET, Errno::ECONNREFUSED,
                     Errno::ETIMEDOUT, EOFError, SocketError, OpenSSL::SSL::SSLError ].freeze
  # La revisión no salió. El mensaje es solo la causa ("http_529", "unusable_suggestion"): va a los logs, a
  # Sentry y a la historia de la carta, así que nunca lleva el texto de la carta ni lo que contestó la API.
  class Failed < StandardError; end
  # Un error de la API que vale la pena reintentar (ver RETRY_CODES).
  class TransientError < Failed; end
  MAX_TOKENS = 1_000
  FIELDS = %w[front back hint note].freeze
  # Sube este número cada vez que cambie SYSTEM_PROMPT u OUTPUT_SCHEMA: cada carta guarda con qué
  # versión la revisaron (extra["review"]["prompt_version"]), para comparar meses después.
  # 2 (2026-12-16): una carta al revés (idioma meta al frente) es válida, nunca se voltea (Michael).
  # 4 (2026-12-28; sin medir todavía; propuesta de ChatGPT que trajo Michael): las cartas que no son traducción
  # (definición, hueco, pregunta) valen, y una oración larga no es por eso "dos cosas".
  # 3 (2026-12-27; sin medir): que pruebe una sola cosa (faltaba de los criterios del 13/11), y cuándo
  # un aviso de uso basta para sugerir (antes pedía añadirlo a la nota y a la vez copiar la carta igual).
  PROMPT_VERSION = 4

  SYSTEM_PROMPT = <<~PROMPT.freeze
    You review a flashcard that a language learner wrote themselves. The card has:
    - front: what the learner will see.
    - back: what the learner must answer.
    - hint (optional): an extra clue the learner can open while studying.
    - note (optional): shown with the back (where it came from, when it's used).
    Usually the front is in their native language (or a clue) and the back in the target language.
    Some learners put the target language on the front and the translation on the back: that is a
    valid way to study, not a mistake. Never flip a card or swap its sides.

    Check ONLY these things, in this order (the first ones are the expensive errors):
    1. The target-language side (usually the back) is correct: spelling, grammar, and natural for
       a native speaker. Memorizing a mistake for months is the worst outcome.
    2. For translation cards, both sides convey the same meaning and register. For definitions,
       clues, questions or fill-in-the-blank cards, the answer correctly satisfies the prompt.
    3. Neither the front nor the hint gives away the back (for example, the hint is the answer, or
       the front already contains it). Which side holds which language is the learner's choice,
       never a reason to flag the card.
    4. The card tests one learning objective. A complete sentence, even a long one, can test a
       single construction. Only suggest shortening it when it contains multiple independent things
       to memorize. Preserve context that helps the learner understand or produce the answer.
    5. The front has only one good answer. If several answers would be right and the learner
       clearly means one, add a short clarifier in parentheses to the front.
    6. Usage warnings (vulgar, slang, regional, old-fashioned) never change the front or the back.
       If you are already suggesting a change, add the warning to the note in one short line. If
       nothing else fails, ok is true, with one exception: the target-language side is vulgar or
       offensive and the card doesn't say so. Then ok is false, the only change is that line in
       the note, and the reason is the warning.

    Golden rule: only flag a problem if one of these checks fails. When in doubt, the card is fine.
    Never comment on style, capitalization or punctuation. Change the minimum and keep the
    learner's own words everywhere else.

    Output:
    - ok: true if nothing needs changing.
    - reason: null if ok; otherwise ONE short sentence in the learner's native language, in plain
      words, saying what you changed and why.
    - front, back, hint, note: the full card as you suggest it (when ok, copy the learner's card
      exactly; null for an empty hint or note).
  PROMPT

  NULLABLE = { anyOf: [ { type: "string" }, { type: "null" } ] }.freeze
  OUTPUT_SCHEMA = {
    type: "object", additionalProperties: false,
    properties: { ok: { type: "boolean" }, reason: NULLABLE, front: { type: "string" }, back: { type: "string" },
                  hint: NULLABLE, note: NULLABLE },
    required: %w[ok reason front back hint note]
  }.freeze

  # La historia de cómo nació una carta propia, para extra["review"] (Michael, 2026-12-15: poder ver
  # meses después si se revisó y qué eligió). `review` es lo que trae el formulario o la extensión
  # (nil si no se pidió la revisión): ok, reason, suggested, chosen, meta y draft (tu carta antes de
  # la revisión). Aquí se añaden checked, prompt_version y first_saved (la carta tal como se guardó
  # la primera vez), que pone el servidor. Editar la carta después no toca este hash.
  def self.history(review, saved)
    review = review.respond_to?(:to_unsafe_h) ? review.to_unsafe_h : review.to_h
    review = review.stringify_keys.except("checked", "prompt_version", "first_saved")
    review["checked"] = review.key?("ok") && !failed?(review)
    review["prompt_version"] = PROMPT_VERSION if review["checked"]
    review.merge("first_saved" => saved.to_h.stringify_keys.slice(*FIELDS).compact)
  end

  # ¿Se pidió la revisión y la IA no pudo? "ok" viene true (la carta se guarda), pero nadie la miró.
  def self.failed?(review)
    review.to_h["meta"].to_h["error"].present?
  end

  def self.model
    ENV["CARD_REVIEW_MODEL"] || MODEL_DEFAULT
  end

  # card: { "front" =>, "back" =>, "hint" =>, "note" => }. target/native: Language.
  # Devuelve { "ok" =>, "reason" =>, "card" => {front, back, hint, note}, "meta" => {...} }.
  def self.review(card, target_language:, native_language:)
    card = card.to_h.stringify_keys.slice(*FIELDS).transform_values { |value| value.to_s.strip.presence }
    return ok(card, "model" => "test") if Rails.env.test?
    return sample(card) if Coco.preview? || (Rails.env.development? && AiDictionary.api_key.blank?)

    started_at = Time.current
    attempts = 0
    begin
      attempts += 1
      output, usage = call_api(card, target_language, native_language)
    rescue TransientError, *NETWORK_ERRORS => e
      raise e if attempts > RETRIES

      Rails.logger.info("[card_review] reintento tras #{cause_of(e)}")
      sleep RETRY_PAUSE
      retry
    end
    meta = { "model" => model, "seconds" => (Time.current - started_at).round(2), "usage" => usage, "attempts" => attempts }
    suggested = output.slice(*FIELDS).transform_values { |value| value.to_s.strip.presence }
    return ok(card, meta) if output["ok"] == true
    # "ok: false" con la misma carta, o sin frente o dorso: vio algo pero no hay nada que elegir. La carta se
    # guarda, pero no se dice que está bien
    raise Failed, "unusable_suggestion" if suggested == card || suggested["front"].blank? || suggested["back"].blank?

    { "ok" => false, "reason" => output["reason"].to_s.strip.presence, "card" => suggested, "meta" => meta }
  rescue StandardError => e
    # un error nuevo, sin el original como `cause`: el mensaje de un JSON::ParserError trae la carta
    error = Failed.new(cause_of(e)).tap { |failure| failure.set_backtrace(e.backtrace) }
    Rails.logger.warn("[card_review] #{error.message}")
    Rails.error.report(error, handled: true)
    ok(card, "model" => model, "error" => error.message, "attempts" => attempts.to_i)
  end

  def self.cause_of(error)
    error.is_a?(Failed) ? error.message : error.class.name
  end

  def self.ok(card, meta)
    { "ok" => true, "reason" => nil, "card" => card, "meta" => meta }
  end

  # En la vista previa de un PR, y en desarrollo sin llave: una sugerencia enlatada que dice que lo es,
  # para poder probar la pantalla sin gastar (como AiDictionary.lookup).
  def self.sample(card)
    { "ok" => false, "reason" => I18n.t("preview.card_review"), "card" => card.merge("back" => "#{card['back']} (Coco)"),
      "meta" => { "model" => "test" } }
  end

  def self.call_api(card, target_language, native_language)
    content = { target_language: target_language&.name, native_language: native_language&.name || "English" }
              .merge(card.compact).to_json
    response = HTTParty.post(
      AiDictionary::API_URL,
      timeout: TIMEOUT,
      headers: { "x-api-key" => AiDictionary.api_key, "anthropic-version" => AiDictionary::ANTHROPIC_VERSION,
                 "content-type" => "application/json" },
      body: {
        model: model, max_tokens: MAX_TOKENS,
        thinking: AiDictionary.thinking_config(model), # revisar una carta no necesita pensar: velocidad
        system: SYSTEM_PROMPT,
        output_config: { format: { type: "json_schema", schema: OUTPUT_SCHEMA } },
        messages: [ { role: "user", content: content } ]
      }.compact.to_json
    )
    unless response.code == 200
      error = RETRY_CODES.include?(response.code) || response.code >= 500 ? TransientError : Failed
      raise error, "http_#{response.code}"
    end

    parsed = JSON.parse(response.body)
    # cortada (max_tokens) o rechazada (refusal): no es una revisión completa, aunque el JSON se lea
    raise Failed, "stop_#{parsed['stop_reason'] || 'unknown'}" unless parsed["stop_reason"] == "end_turn"

    text = (parsed["content"] || []).find { |block| block["type"] == "text" }&.dig("text")
    [ AiText.repair(JSON.parse(text.to_s)), parsed["usage"] ]
  end

  private_class_method :ok, :sample, :cause_of, :call_api
end
