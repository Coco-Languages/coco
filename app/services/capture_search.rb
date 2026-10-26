# Buscar un término en el AI Dictionary y dejarlo capturado (state: captured).
# Lo usan las dos puertas: la API de la extensión y la página de búsqueda.
#
# Si ya se preguntó exactamente lo mismo (misma palabra y mismo contexto), recicla sin llamar a
# la IA: ver #recycle. Si no, busca la acepción en el diccionario de Coco (Sense + SensePicker) y
# solo si no está llama a la IA, que crea la acepción. Cada búsqueda suma su oración como ejemplo.
class CaptureSearch
  Result = Struct.new(:term, :data)

  # params: word_or_phrase (requerido), context_sentence, context_url, mode_hint
  #         ('meaning' | 'expression'), known_language_hint
  #         force_new_sense: true = "¿No es este sentido?": ni reciclar ni reusar acepción
  def initialize(user_language:, native_language:, params:)
    @user_language = user_language
    @native_language = native_language
    @params = params.to_h.symbolize_keys
  end

  # Lanza AiDictionary::Error si la IA falla. Con bloque, recibe la cabeza de la respuesta
  # (AiDictionary::HEAD_KEYS) en cuanto llega, antes del matiz; si se recicla o se reusa una
  # acepción, la respuesta completa ya está y no hay cabeza que adelantar.
  def call(&on_head)
    key = lookup_key
    unless @params[:force_new_sense]
      recycled = recycle(key)
      return recycled if recycled

      sense, picker_meta = pick_sense
      return reuse(sense, key, picker_meta) if sense
    end

    result = AiDictionary.lookup(
      word_or_phrase: @params[:word_or_phrase],
      context_sentence: @params[:context_sentence],
      target_language: @user_language.language.name,
      native_language: @native_language&.name,
      known_language_hint: @params[:known_language_hint],
      mode_hint: @params[:mode_hint],
      &on_head
    )

    data = result.data
    sense = record_sense(data, picker_meta)
    # entrada aparte solo si el selector de verdad dijo "ninguna de las guardadas": sin selector
    # (sin oración, sin candidatas o falló) no sabemos si es otro sentido, y se reusa por texto
    term = find_or_capture(data, sense, split: @params[:force_new_sense].present? || picker_meta.to_h["picker_choice"] == 0)
    # Cada búsqueda deja su AiResponse con SU contexto, aunque el término ya existiera: es un
    # encuentro nuevo en el mundo real (times_seen) y la respuesta explica ESTA oración.
    meta = result.meta.merge(encounter_meta(key)).merge(picker_meta || {})
    meta["sense_id"] = sense.id if sense
    add_encounter(term, sense, data, meta)
  end

  # "¿Qué onda?" y "qué onda" son el mismo término: fuera signos y espacios de los extremos.
  # Los acentos se quedan: "qué" y "que" pueden ser palabras distintas.
  def self.normalized_term(text)
    text.to_s.strip.gsub(/\A[¿¡"'«“\s]+|[?!.,;:"'»”\s]+\z/, "")
  end

  private

  # Deduplicación: una sola entrada por término en cada idioma. Si ya existe (sin importar
  # mayúsculas), se reusa, y con ella su banda de frecuencia: la PRIMERA medición gana. El modelo
  # da ±1 banda entre llamadas, y una palabra que salta entre "Común" e "Intermedia" le quita
  # confianza a la etiqueta, al color y al veredicto.
  #
  # Límite conocido: dos sentidos distintos del mismo término ("banco" asiento / "banco" dinero)
  # caen en la misma entrada. La definición canónica es la primera; las siguientes quedan como
  # AiResponses con su propio contexto.
  #
  # split: true = la entrada es la de esa acepción ("banco" asiento y "banco" dinero son dos); una
  # entrada del mismo texto sin acepción la adopta. Sin split, una entrada por texto, como antes.
  def find_or_capture(data, sense = nil, split: false)
    term_text = self.class.normalized_term(data["analyzed_unit"].presence || @params[:word_or_phrase])
    same_text = @user_language.captured_terms.where("LOWER(term) = ?", term_text.downcase).order(:created_at)
    existing = @user_language.captured_terms.find_by(sense_id: sense.id) if sense
    existing ||= split ? same_text.find_by(sense_id: nil) : same_text.first

    if existing
      changes = {}
      changes[:state] = :captured if existing.state_discarded? # volver a topártela la rescata
      # entradas viejas sin banda: se completa con la primera medición que llegue
      changes[:frequency_level] = data["frequency_level"] if existing.frequency_level.nil?
      changes[:transparency] = data["transparency"] if existing.transparency.nil?
      changes[:sense_id] = sense.id if sense && existing.sense_id.nil?
      existing.update!(changes) if changes.any?
      return existing
    end

    # Si el modelo determinó que la unidad de significado es otra (click en "onda" dentro de
    # "¿qué onda?"), lo que entra a la lista es la locución: es lo que hay que aprender.
    # Lo que el usuario buscó se preserva en ai_responses.meta para no perder la traza.
    @user_language.captured_terms.create!(
      term: term_text,
      context: @params[:context_sentence],
      translation: rendered_gloss(data),
      frequency_level: data["frequency_level"],
      transparency: data["transparency"],
      context_url: @params[:context_url],
      sense: sense
    )
  end

  # Las acepciones solo existen para "¿qué quiere decir?" en el idioma meta: una búsqueda
  # "¿cómo digo?" o en otro idioma no es una acepción del diccionario.
  def sense_lookup?
    @params[:mode_hint].to_s != "expression"
  end

  def pick_sense
    return [ nil, nil ] unless sense_lookup?

    candidates = Sense.candidates_for(@params[:word_or_phrase], language: @user_language.language, native_language: @native_language)
    return [ nil, { "picker_candidates" => [] } ] if candidates.empty?

    SensePicker.pick(word: @params[:word_or_phrase], context: @params[:context_sentence], candidates: candidates)
  end

  # Acepción nueva solo cuando se sabe que es nueva: no había ninguna guardada, el selector dijo
  # "ninguna", o el usuario rechazó la reusada. Si el selector no contestó (falló, sin API key),
  # guardarla duplicaría una acepción que quizás ya existe.
  def record_sense(data, picker_meta)
    # sin oración no hay sentido que distinguir: la respuesta es la acepción principal, y guardarla
    # duplicaría acepciones cada vez que alguien busca la palabra suelta
    return nil unless sense_lookup? && data["detected_case"] == "target_language" && @params[:context_sentence].present?

    known_new = @params[:force_new_sense].present? || picker_meta.to_h["picker_choice"] == 0 ||
                picker_meta.to_h["picker_candidates"] == []
    return nil unless known_new

    Sense.record!(data: data, searched: @params[:word_or_phrase], language: @user_language.language, native_language: @native_language)
  end

  # La acepción ya estaba: se muestra sin llamar a la IA completa y esta oración se suma como ejemplo.
  def reuse(sense, key, picker_meta)
    data = sense.data_for(@params[:word_or_phrase])
    term = find_or_capture(data, sense, split: true)
    add_encounter(term, sense, data, encounter_meta(key).merge(picker_meta).merge("sense_id" => sense.id, "reused_sense" => true))
  end

  def add_encounter(term, sense, data, meta)
    response = term.ai_responses.create!(question: nil, response_json: data, meta: meta)
    sense&.add_example!(user: term.user, sentence: @params[:context_sentence], context_url: @params[:context_url], ai_response: response)
    Result.new(term, data)
  end

  # Reciclaje: misma palabra + mismo contexto (+ mismos idiomas, pistas, modelo y prompt) ⇒ la
  # respuesta sería la misma, así que se devuelve la guardada sin llamar a la IA: gratis e
  # instantáneo. Vale entre usuarios: la respuesta no depende de quién pregunta, solo de la llave.
  # Contexto distinto ⇒ se vuelve a preguntar: otro contexto puede ser otro sentido ("banco").
  #
  # Si la llave ya está en TU entrada, es la misma oración vista otra vez (un re-clic), no un
  # encuentro nuevo: no se duplica la AiResponse ni sube times_seen.
  def recycle(key)
    # una respuesta que salió de reusar acepción no se recicla: si el selector se equivocó, el
    # otro usuario recibiría el error sin el "¿No es este sentido?" (y sin pasar por el selector)
    cached = AiResponse.where(question: nil).where("meta->>'lookup_key' = ?", key)
                       .where("meta->>'reused_sense' IS NULL").order(created_at: :desc).first
    return nil if cached.nil?

    data = cached.response_json
    sense = Sense.find_by(id: cached.meta["sense_id"])
    term = find_or_capture(data, sense, split: sense.present?)
    return Result.new(term, data) if term.ai_responses.any? { |r| r.meta.is_a?(Hash) && r.meta["lookup_key"] == key }

    meta = encounter_meta(key).merge("recycled_from" => cached.id, "model" => cached.meta["model"])
    meta["sense_id"] = sense.id if sense
    add_encounter(term, sense, data, meta)
  end

  def lookup_key
    parts = [
      self.class.normalized_term(@params[:word_or_phrase]).downcase,
      @params[:context_sentence].to_s.squish.downcase,
      @user_language.language.name, @native_language&.name,
      @params[:mode_hint].presence || "meaning", @params[:known_language_hint].to_s,
      AiDictionary.model, AiDictionary::PROMPT_FINGERPRINT
    ]
    Digest::SHA256.hexdigest(parts.join("\u0001"))
  end

  def encounter_meta(key)
    { "lookup_key" => key, "searched_term" => @params[:word_or_phrase],
      "context_sentence" => @params[:context_sentence], "context_url" => @params[:context_url],
      "mode_hint" => @params[:mode_hint], "known_language_hint" => @params[:known_language_hint] }.compact
  end

  def rendered_gloss(result)
    gloss = result["short_gloss"] || {}
    [ gloss["disambiguator"].presence && "(#{gloss['disambiguator'].to_s.delete('()')})", gloss["translation"] ].compact.join(" ")
  end
end
