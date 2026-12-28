# Buscar una palabra PARA APRENDERLA: consulta el diccionario (DictionaryLookup) y anota la palabra en
# el recorrido de quien busca, su entrada (CapturedTerm, state: captured), con la respuesta y esta
# oración como encuentro. Lo usan las dos puertas: la página de búsqueda y la API de la extensión.
#
# Son dos operaciones distintas (Michael, 2026-12-24; coco-hq/decisions.md): consultar no obliga a
# capturar. Lo que solo consulta (p. ej. buscar algo para explicárselo a un amigo,
# SharedDefinitionsController) usa DictionaryLookup y no pasa por aquí. Aquí va solo lo de la entrada.
class CaptureSearch
  # response = la AiResponse de lo que se muestra: las cartas salen de ESA (FlashcardCandidates), no
  # de otra búsqueda de la misma entrada (Paco, 24/11: dos búsquedas de "esperar con ansias" dieron
  # opciones distintas y "Añadir al mazo" de la 2.ª armaba la carta con la 2.ª opción de la 1.ª).
  Result = Struct.new(:term, :data, :response)

  # params: los de DictionaryLookup.
  def initialize(user_language:, native_language:, params:)
    @user_language = user_language
    @params = params.to_h.symbolize_keys
    @lookup = DictionaryLookup.new(language: user_language.language, native_language: native_language, params: @params,
                                   user: user_language.user, saved_band: ->(text, head) { saved_band(text, head) })
  end

  # Lanza AiDictionary::Error si la IA falla. Con bloque, recibe la cabeza de la respuesta en cuanto
  # llega (ver DictionaryLookup#call).
  def call(&on_head)
    term = nil
    answer = @lookup.call(on_head: on_head, record: ->(found) { term = record(found) })
    Result.new(term, answer.data, answer.response)
  end

  # Guardar una definición compartida (SharedDefinition): la misma anotación que una búsqueda, sin buscar.
  def self.from_shared(shared, user_language:)
    capture = new(user_language: user_language, native_language: shared.native_language,
                  params: { word_or_phrase: shared.word, context_sentence: shared.context,
                            mode_hint: shared.ai_response&.meta&.dig("mode_hint") })
    capture.from_shared(shared)
  end

  def from_shared(shared)
    ApplicationRecord.transaction do
      # dos toques a la vez: el segundo espera y encuentra lo que dejó el primero
      User.where(id: @user_language.user_id).lock.pick(:id)
      answer = @lookup.from_shared(shared)
      Result.new(record(answer), answer.data, answer.response)
    end
  end

  def self.normalized_term(text)
    DictionaryLookup.normalized_term(text)
  end

  # El gloss en una línea que guarda la entrada (CapturedTerm#translation)
  def self.rendered_gloss(result)
    gloss = result["short_gloss"] || {}
    [ gloss["disambiguator"].presence && "(#{gloss['disambiguator'].to_s.delete('()')})", gloss["translation"] ].compact.join(" ")
  end

  private

  # La consulta pasa a ser un encuentro de tu entrada (times_seen cuenta sus respuestas).
  def record(answer)
    term = find_or_capture(answer.data, answer.sense)
    # nil también si ya lo habías consultado sin capturar (para un amigo): ahora sí es tuyo
    if answer.response.captured_term_id.nil?
      answer.response.update!(captured_term: term, content_id: @params[:content_id])
    elsif answer.response.captured_term_id != term.id
      # tu consulta de antes quedó en otra entrada: esta también necesita su respuesta
      # (dup trae sus corrections: por eso la copia va sin ellas aplicadas)
      copied = answer.response.answer(corrected: false)
      answer.response = answer.response.dup.tap { |copy| copy.update!(captured_term: term, response_json: copied, content_id: @params[:content_id]) }
    end
    term
  end

  def saved_band(text, head)
    without_sense(text, head)&.frequency_level
  end

  # Deduplicación: una sola entrada por término en cada idioma. Si ya existe (sin importar
  # mayúsculas), se reusa, y con ella su banda de frecuencia: la PRIMERA medición gana. El modelo
  # da ±1 banda entre llamadas, y una palabra que salta entre "Común" e "Intermedia" le quita
  # confianza a la etiqueta, al color y al veredicto.
  #
  # Una entrada por acepción, estricto: con acepción, solo la entrada de esa acepción ("banco"
  # asiento y "banco" dinero son dos); sin acepción (sin oración, ¿cómo digo?, selector caído), solo
  # la entrada del mismo texto sin acepción, "significado desconocido", y del mismo tipo: "pie" que buscas para
  # entender y "pie" que quieres decir son dos (CapturedTerm.kind_of). Nunca se cruzan: si una
  # búsqueda con acepción adoptara la entrada sin acepción, la entrada diría "asiento" con la
  # respuesta (y las cartas) de "bank".
  #
  # La entrada es el lema ("correr") y guarda la forma vista ("corriste") en `form`: la lista dice
  # "correr (corriste)". Sin lema (¿cómo digo?, otro idioma, respuestas viejas), lo buscado.
  def find_or_capture(data, sense = nil)
    seen = self.class.normalized_term(data["analyzed_unit"].presence || @params[:word_or_phrase])
    lemma = data["lemma"].presence if data["detected_case"] == "target_language"
    term_text = sense&.lemma_text || lemma&.then { |lemma| self.class.normalized_term(lemma) }.presence || seen
    existing = sense ? @user_language.captured_terms.find_by(sense_id: sense.id) : without_sense(term_text, data)

    if existing
      changes = {}
      changes[:state] = :captured if existing.state_discarded? # volver a topártela la rescata
      # entradas viejas sin banda: se completa con la primera medición que llegue
      changes[:frequency_level] = data["frequency_level"] if existing.frequency_level.nil?
      # y la que nació de una respuesta vacía, con la traducción de esta
      changes[:translation] = self.class.rendered_gloss(data) if existing.translation.blank?
      existing.update!(changes) if changes.any?
      return existing
    end

    # Si el modelo determinó que la unidad de significado es otra (click en "onda" dentro de
    # "¿qué onda?"), lo que entra a la lista es la locución: es lo que hay que aprender.
    # Lo que el usuario buscó se preserva en ai_responses.meta para no perder la traza.
    @user_language.captured_terms.create!(
      term: term_text,
      form: (seen unless seen.casecmp?(term_text)),
      context: @params[:context_sentence],
      translation: self.class.rendered_gloss(data),
      frequency_level: data["frequency_level"],
      context_url: @params[:context_url],
      sense: sense,
      kind: CapturedTerm.kind_of(data)
    )
  end

  def without_sense(text, data)
    @user_language.captured_terms.where("LOWER(term) = ?", text.downcase)
                  .where(sense_id: nil, kind: CapturedTerm.kind_of(data)).order(:created_at).first
  end
end
