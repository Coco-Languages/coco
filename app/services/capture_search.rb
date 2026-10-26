# Buscar un término en el AI Dictionary y dejarlo capturado (state: captured).
# Lo usan las dos puertas: la API de la extensión y la página de búsqueda.
#
# Si ya se preguntó exactamente lo mismo (misma palabra y mismo contexto), recicla sin llamar a
# la IA: ver #recycle.
class CaptureSearch
  Result = Struct.new(:term, :data)

  # params: word_or_phrase (requerido), context_sentence, context_url, mode_hint
  #         ('meaning' | 'expression'), known_language_hint, context_type, context_id
  def initialize(role:, native_language:, params:)
    @role = role
    @native_language = native_language
    @params = params.to_h.symbolize_keys
  end

  # Lanza AiDictionary::Error si la IA falla.
  def call
    key = lookup_key
    recycled = recycle(key)
    return recycled if recycled

    result = AiDictionary.lookup(
      word_or_phrase: @params[:word_or_phrase],
      context_sentence: @params[:context_sentence],
      target_language: @role.language.name,
      native_language: @native_language&.name,
      known_language_hint: @params[:known_language_hint],
      mode_hint: @params[:mode_hint]
    )

    data = result.data
    term = find_or_capture(data)
    # Cada búsqueda deja su AiResponse con SU contexto, aunque el término ya existiera: es un
    # encuentro nuevo en el mundo real (times_seen) y la respuesta explica ESTA oración.
    term.ai_responses.create!(question: nil, response_json: data, meta: result.meta.merge(encounter_meta(key)))
    Result.new(term, data)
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
  def find_or_capture(data)
    term_text = self.class.normalized_term(data["analyzed_unit"].presence || @params[:word_or_phrase])
    existing = @role.captured_terms.where("LOWER(term) = ?", term_text.downcase).order(:created_at).first

    if existing
      changes = {}
      changes[:state] = :captured if existing.state_discarded? # volver a topártela la rescata
      # entradas viejas sin banda: se completa con la primera medición que llegue
      changes[:frequency_level] = data["frequency_level"] if existing.frequency_level.nil?
      changes[:transparency] = data["transparency"] if existing.transparency.nil?
      existing.update!(changes) if changes.any?
      return existing
    end

    # Si el modelo determinó que la unidad de significado es otra (click en "onda" dentro de
    # "¿qué onda?"), lo que entra a la lista es la locución: es lo que hay que aprender.
    # Lo que el usuario buscó se preserva en ai_responses.meta para no perder la traza.
    @role.captured_terms.create!(
      term: term_text,
      context: @params[:context_sentence],
      translation: rendered_gloss(data),
      frequency_level: data["frequency_level"],
      transparency: data["transparency"],
      contextable_type: CONTEXTABLE_CLASS[@params[:context_type]],
      contextable_id: @params[:context_id],
      context_url: @params[:context_url]
    )
  end

  # Mismo mapa que Api::V1::SearchController::CONTEXTABLE_CLASS en la app vieja.
  CONTEXTABLE_CLASS = { "user_output" => "UserOutput", "media_text" => "MediaText", "item" => "Item" }.freeze

  # Reciclaje: misma palabra + mismo contexto (+ mismos idiomas, pistas, modelo y prompt) ⇒ la
  # respuesta sería la misma, así que se devuelve la guardada sin llamar a la IA: gratis e
  # instantáneo. Vale entre usuarios: la respuesta no depende de quién pregunta, solo de la llave.
  # Contexto distinto ⇒ se vuelve a preguntar: otro contexto puede ser otro sentido ("banco").
  #
  # Si la llave ya está en TU entrada, es la misma oración vista otra vez (un re-clic), no un
  # encuentro nuevo: no se duplica la AiResponse ni sube times_seen.
  def recycle(key)
    cached = AiResponse.where(question: nil).where("meta->>'lookup_key' = ?", key).order(created_at: :desc).first
    return nil if cached.nil?

    data = cached.response_json
    term = find_or_capture(data)
    unless term.ai_responses.any? { |r| r.meta.is_a?(Hash) && r.meta["lookup_key"] == key }
      term.ai_responses.create!(
        question: nil,
        response_json: data,
        meta: encounter_meta(key).merge("recycled_from" => cached.id, "model" => cached.meta["model"])
      )
    end
    Result.new(term, data)
  end

  def lookup_key
    parts = [
      self.class.normalized_term(@params[:word_or_phrase]).downcase,
      @params[:context_sentence].to_s.squish.downcase,
      @role.language.name, @native_language&.name,
      @params[:mode_hint].presence || "meaning", @params[:known_language_hint].to_s,
      AiDictionary.model, AiDictionary::PROMPT_FINGERPRINT
    ]
    Digest::SHA256.hexdigest(parts.join("\u0001"))
  end

  def encounter_meta(key)
    { "lookup_key" => key, "searched_term" => @params[:word_or_phrase],
      "context_sentence" => @params[:context_sentence], "context_url" => @params[:context_url] }
  end

  def rendered_gloss(result)
    gloss = result["short_gloss"] || {}
    [ gloss["disambiguator"].presence && "(#{gloss['disambiguator'].to_s.delete('()')})", gloss["translation"] ].compact.join(" ")
  end
end
