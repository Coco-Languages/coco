# Una búsqueda del diccionario de punta a punta, y su captura: deja la entrada en tu lista
# (CapturedTerm, state: captured) con la respuesta y esta oración como ejemplo. Lo usan las dos
# puertas: la página de búsqueda y la API de la extensión.
#
# Orden (#call), de lo más barato a lo más caro:
#   1. Reciclar: misma palabra + misma oración ya preguntada ⇒ la respuesta guardada (#recycle).
#      Sin oración, también otra forma del mismo lema ("milagros" ⇒ "milagro") (#recycle_lemma).
#   2. Acepciones guardadas de los lemas de la palabra (Sense.candidates_for) ⇒ SensePicker elige.
#      Si elige una, se reusa (traducida a tu nativo si hace falta, SenseTranslator), con la nota
#      de lo que agrega esta oración que el selector escribe en la misma llamada.
#   3. Si no: la llamada completa (AiDictionary), que dice el lema. Si ese lema tiene acepciones
#      que el selector no vio, elige de nuevo (#settle_sense); si no, nace una acepción nueva y
#      SenseDedupeJob revisa en segundo plano que no sea un duplicado.
# Diseño: coco-hq/docs/diccionario-por-acepciones.md.
class CaptureSearch
  # response = la AiResponse de lo que se muestra: las cartas salen de ESA (FlashcardCandidates), no
  # de otra búsqueda de la misma entrada (Paco, 24/11: dos búsquedas de "esperar con ansias" dieron
  # opciones distintas y "Añadir al mazo" de la 2.ª armaba la carta con la 2.ª opción de la 1.ª).
  Result = Struct.new(:term, :data, :response)

  # params: word_or_phrase (requerido), context_sentence, context_url, mode_hint
  #         ('meaning' | 'expression'), known_language_hint
  #         force_new_sense: true = "¿No es este sentido?": ni reciclar ni reusar acepción
  #         rejected_sense_id: la acepción que el usuario rechazó (la fusión lo tiene en cuenta)
  def initialize(user_language:, native_language:, params:)
    @user_language = user_language
    @native_language = native_language
    @params = params.to_h.symbolize_keys
  end

  # Lanza AiDictionary::Error si la IA falla. Con bloque, recibe la cabeza de la respuesta
  # (AiDictionary::HEAD_KEYS) en cuanto llega, antes del matiz; si se recicla o se reusa una
  # acepción, la respuesta completa ya está y no hay cabeza que adelantar.
  def call(&on_head)
    return search(&on_head) if @params[:force_new_sense]

    SearchInFlight.run([ @user_language.user_id, lookup_key ]) { search(&on_head) }.first
  end

  private

  def search(&on_head)
    key = lookup_key
    unless @params[:force_new_sense]
      recycled = recycle_sense || recycle(key) || recycle_lemma
      return recycled if recycled

      picked, picker_meta = pick_sense
      if picked
        reused = picked.data_for(@params[:word_or_phrase], @native_language) || translate(picked, picker_meta)
        return reuse(picked, reused, key, picker_meta) if reused
        # si la traducción falló, la llamada completa contesta y su respuesta queda como la traducción
      end
    end

    result = AiDictionary.lookup(
      word_or_phrase: @params[:word_or_phrase],
      context_sentence: @params[:context_sentence],
      target_language: @user_language.language.name,
      native_language: @native_language&.name,
      known_language_hint: @params[:known_language_hint],
      mode_hint: @params[:mode_hint],
      &(on_head && ->(head) { on_head.call(with_saved_band(head, picker_meta)) })
    )

    data = result.data
    lemma = learn_lemma(data)
    sense, picker_meta = settle_sense(data, lemma, picker_meta, picked)
    term = find_or_capture(data, sense)
    # Cada búsqueda deja su AiResponse con SU contexto, aunque el término ya existiera: es un
    # encuentro nuevo en el mundo real (times_seen) y la respuesta explica ESTA oración.
    meta = result.meta.merge(encounter_meta(key)).merge(picker_meta || {})
    meta["sense_id"] = sense.id if sense
    # "¿No es este sentido?": la búsqueda rechazada se borra, así que el rechazo queda anotado aquí
    meta["rejected_sense_id"] = rejected_sense.id if rejected_sense
    if sense && sense == rejected_sense
      meta["only_sense"] = true
      data = keep_rejected(sense, data)
    end
    meta["lemma_key"] = lemma_key(lemma.key) if lemma && lemma_recyclable?
    add_encounter(term, sense, data, meta).tap do
      # al final, con la entrada y el ejemplo ya guardados: si el job fusiona antes, los movería a
      # una acepción borrada. ¿Ya existía con otras palabras?
      SenseDedupeJob.perform_later(@new_sense.id, @params[:rejected_sense_id], @params[:context_sentence]) if @new_sense
    end
  end

  # "¿Qué onda?" y "qué onda" son el mismo término: fuera signos y espacios de los extremos.
  # Los acentos se quedan: "qué" y "que" pueden ser palabras distintas.
  def self.normalized_term(text)
    text.to_s.strip.gsub(/\A[¿¡"'«“\s]+|[?!.,;:"'»”\s]+\z/, "")
  end

  private

  # La cabeza (búsqueda en dos tiempos) con la banda guardada si el término ya está en tu lista: la
  # primera medición gana (ver #find_or_capture), y sin esto la cabeza mostraría la banda nueva y la
  # página completa la guardada. Solo para la entrada sin acepción: con oración, la llamada completa
  # termina en una acepción nueva (entrada nueva, la banda nueva vale), salvo si el selector falló.
  def with_saved_band(head, picker_meta)
    return head if @params[:force_new_sense].present?
    return head if sense_lookup? && @params[:context_sentence].present? && !picker_meta.to_h.key?("picker_error")

    lemma = head["lemma"].presence if head["detected_case"] == "target_language"
    text = self.class.normalized_term(lemma || head["analyzed_unit"].presence || @params[:word_or_phrase])
    saved = same_text(text).find_by(sense_id: nil)&.frequency_level
    saved ? head.merge("frequency_level" => saved) : head
  end

  # Deduplicación: una sola entrada por término en cada idioma. Si ya existe (sin importar
  # mayúsculas), se reusa, y con ella su banda de frecuencia: la PRIMERA medición gana. El modelo
  # da ±1 banda entre llamadas, y una palabra que salta entre "Común" e "Intermedia" le quita
  # confianza a la etiqueta, al color y al veredicto.
  #
  # Una entrada por acepción, estricto: con acepción, solo la entrada de esa acepción ("banco"
  # asiento y "banco" dinero son dos); sin acepción (sin oración, ¿cómo digo?, selector caído), solo
  # la entrada del mismo texto sin acepción, "significado desconocido". Nunca se cruzan: si una
  # búsqueda con acepción adoptara la entrada sin acepción, la entrada diría "asiento" con la
  # respuesta (y las cartas) de "bank".
  #
  # La entrada es el lema ("correr") y guarda la forma vista ("corriste") en `form`: la lista dice
  # "correr (corriste)". Sin lema (¿cómo digo?, otro idioma, respuestas viejas), lo buscado.
  def find_or_capture(data, sense = nil)
    seen = self.class.normalized_term(data["analyzed_unit"].presence || @params[:word_or_phrase])
    lemma = data["lemma"].presence if data["detected_case"] == "target_language"
    term_text = sense&.lemma_text || lemma&.then { |lemma| self.class.normalized_term(lemma) }.presence || seen
    existing = sense ? @user_language.captured_terms.find_by(sense_id: sense.id) : same_text(term_text).find_by(sense_id: nil)

    if existing
      changes = {}
      changes[:state] = :captured if existing.state_discarded? # volver a topártela la rescata
      # entradas viejas sin banda: se completa con la primera medición que llegue
      changes[:frequency_level] = data["frequency_level"] if existing.frequency_level.nil?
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
      translation: rendered_gloss(data),
      frequency_level: data["frequency_level"],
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

    candidates = Sense.candidates_for(@params[:word_or_phrase], language: @user_language.language,
                                                                context: @params[:context_sentence])
    return [ nil, { "picker_candidates" => [] } ] if candidates.empty?

    picked, meta, @picker_note = SensePicker.pick_sense(word: @params[:word_or_phrase], context: @params[:context_sentence],
                                                  candidates: candidates, native_language: @native_language)
    [ picked, meta ]
  end

  # El lema que dijo la IA ("correr" para "corriste"). El par forma → lema se aprende: la próxima
  # vez esa forma ya encuentra las acepciones del lema antes de la llamada completa. Así se tapan
  # solos los huecos de la lista sembrada ("dámelo", jerga). Sin lema (una oración entera, no una
  # entrada de diccionario) no hay lema ni acepción: la entrada es lo buscado.
  def learn_lemma(data)
    return nil unless sense_lookup? && data["detected_case"] == "target_language"
    return nil if Lemma.key_for(data["lemma"]).blank?

    lemma = Lemma.for!(@user_language.language, data["lemma"])
    Inflection.learn!(data["analyzed_unit"].presence || @params[:word_or_phrase], lemma)
    lemma
  end

  # ¿De qué acepción es la respuesta completa? Devuelve [acepción, picker_meta].
  #
  # Acepción nueva solo cuando se sabe que es nueva: el lema no tenía ninguna, el selector dijo
  # "ninguna", o el usuario rechazó la reusada. Si el selector no contestó (falló, sin API key),
  # guardarla duplicaría una acepción que quizás ya existe.
  def settle_sense(data, lemma, picker_meta, picked)
    # sin oración no hay sentido que distinguir: la respuesta es la acepción principal, y guardarla
    # duplicaría acepciones cada vez que alguien busca la palabra suelta
    return [ nil, picker_meta ] if lemma.nil? || @params[:context_sentence].blank?
    # el traductor falló y contestó la llamada completa: su respuesta es la traducción de la elegida,
    # solo si habla del mismo lema (si analizó otra cosa, "qué onda" en vez de "onda", sigue abajo)
    if picked&.lemma_id == lemma.id
      picked.translate!(@native_language, Sense.native_part(data))
      return [ picked, picker_meta ]
    end
    if @params[:force_new_sense]
      # "¿No es este sentido?": la llamada completa lee la oración sin saber qué rechazaste (una
      # segunda opinión sin sesgo). Si vuelve con la misma acepción, el selector tenía razón: se queda
      # la original y se avisa, sin duplicado ni etiquetas que saltan ("workload", Paco 2026-11-10)
      return [ rejected_sense, picker_meta ] if same_as_rejected?(data, lemma)

      return [ record_sense(data, lemma), picker_meta ]
    end

    picker_meta = picker_meta.to_h
    known_new = picker_meta["picker_choice"] == 0 || picker_meta["picker_candidates"] == []

    # El lema puede tener acepciones que el selector no vio: una forma que el diccionario todavía
    # no ligaba a su lema ("corriste" antes de aprenderla). Se le pregunta ahora, con la respuesta
    # completa ya en mano: si es una de ellas, la entrada es esa y no nace un duplicado.
    unseen = Sense.live.where(lemma: lemma).preload(:lemma)
                  .where.not(id: picker_meta["picker_candidates"].to_a)
                  .order(sense_examples_count: :desc, id: :asc).limit(Sense::MAX_CANDIDATES).to_a
    if unseen.any?
      sense, late_meta = SensePicker.pick_sense(word: @params[:word_or_phrase], context: @params[:context_sentence], candidates: unseen)
      picker_meta = picker_meta.merge(late_meta.transform_keys { |k| "late_#{k}" })
      return [ sense.tap { |s| s.translate!(@native_language, Sense.native_part(data)) }, picker_meta ] if sense

      known_new &&= late_meta["picker_choice"] == 0
    end
    return [ nil, picker_meta.presence ] unless known_new

    [ record_sense(data, lemma), picker_meta.presence ]
  end

  # La acepción rechazada ("¿No es este sentido?"), viva: si ya se fusionó, aquella en la que quedó.
  def rejected_sense
    return @rejected_sense if defined?(@rejected_sense)

    sense = Sense.find_by(id: @params[:rejected_sense_id]) if @params[:rejected_sense_id]
    sense = sense.merged_into while sense&.merged_into_id
    @rejected_sense = sense
  end

  def same_as_rejected?(data, lemma)
    return false unless rejected_sense&.lemma_id == lemma.id

    SensePicker.same_sense?(Sense.new(lemma: lemma, data: Sense.target_part(data)), rejected_sense,
                            sentence: @params[:context_sentence])
  end

  # La respuesta de la acepción original (sus etiquetas, no las de la llamada nueva), con lo que la
  # llamada nueva dijo de ESTA oración. Sin traducción a tu nativo, la respuesta nueva tal cual.
  def keep_rejected(sense, data)
    original = sense.data_for(@params[:word_or_phrase], @native_language) or return data
    %w[target_language_version native_language_version].each do |version|
      note = data.dig("meaning", version, "contextual_meaning")
      original["meaning"][version]["contextual_meaning"] = note if note && original.dig("meaning", version)
    end
    original["form_translation"] = data["form_translation"]
    original
  end

  def same_text(text)
    @user_language.captured_terms.where("LOWER(term) = ?", text.downcase).order(:created_at)
  end

  def record_sense(data, lemma)
    @new_sense = Sense.record!(data: data, lemma: lemma, native_language: @native_language)
  end

  # La acepción todavía no está en tu idioma nativo: se traduce (SenseTranslator, barato) en vez de
  # regenerarla. Devuelve la respuesta lista para mostrar, o nil si falló.
  def translate(sense, picker_meta)
    data, meta = SenseTranslator.translate(sense, @native_language)
    sense.translate!(@native_language, data)
    picker_meta.merge!(meta)
    sense.data_for(@params[:word_or_phrase], @native_language)
  rescue StandardError => e
    Rails.logger.warn("SenseTranslator falló, se sigue con la llamada completa: #{e.class}: #{e.message}")
    Rails.error.report(e, handled: true)
    nil
  end

  # La acepción ya estaba: se muestra sin llamar a la IA completa y esta oración se suma como ejemplo,
  # con su nota "En esta oración" (la escribió el selector; sin nota si no agrega nada) y la
  # traducción de la forma buscada, que no está en la acepción ("fui" → "I went").
  def reuse(sense, data, key, picker_meta)
    if @picker_note
      data["meaning"]["target_language_version"]["contextual_meaning"] = @picker_note["target"]
      data["meaning"]["native_language_version"]["contextual_meaning"] = @picker_note["native"]
      data["form_translation"] = @picker_note["form"]
    end
    term = find_or_capture(data, sense)
    add_encounter(term, sense, data, encounter_meta(key).merge(picker_meta).merge("sense_id" => sense.id, "reused_sense" => true))
  end

  def add_encounter(term, sense, data, meta)
    # content_id: el contenido de Consumir donde tocaste la palabra (ya validado por el controlador)
    response = term.ai_responses.create!(question: nil, response_json: data, meta: meta, content_id: @params[:content_id])
    sense&.add_example!(user: term.user, sentence: @params[:context_sentence], context_url: @params[:context_url],
                        ai_response: response, native_language: @native_language)
    Result.new(term, data, response)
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
    term = find_or_capture(data, sense)
    own = term.ai_responses.find { |r| r.meta.is_a?(Hash) && r.meta["lookup_key"] == key }
    return Result.new(term, data, own) if own

    meta = encounter_meta(key).merge("recycled_from" => cached.id, "model" => cached.meta["model"])
    meta["sense_id"] = sense.id if sense
    add_encounter(term, sense, data, meta)
  end

  # Sin oración, la respuesta es la del lema (su sentido principal), no la de la forma: "milagros"
  # y "Milagro" dan la misma. Se recicla la última respuesta sin oración de ese lema (mismos idiomas,
  # modelo y prompt, como #recycle) si la forma lleva a un solo lema: "fui" (ir, ser) o "como"
  # (comer, como) vuelven a preguntar. Lo único de la forma es form_translation ("miracles"): no se
  # sabe sin preguntar, así que se omite.
  def recycle_lemma
    return nil unless lemma_recyclable?

    lemmas = Lemma.possible_for(@params[:word_or_phrase], language: @user_language.language).limit(2).to_a
    return nil unless lemmas.one?

    cached = AiResponse.where(question: nil).where("meta->>'lemma_key' = ?", lemma_key(lemmas.first.key))
                       .where("meta->>'reused_sense' IS NULL").order(created_at: :desc).first
    return nil if cached.nil?

    data = cached.response_json.deep_dup
    form = self.class.normalized_term(@params[:word_or_phrase])
    cached_form = self.class.normalized_term(cached.meta["searched_term"])
    unless form.casecmp?(cached_form)
      data["form_translation"] = ""
      # si la unidad analizada era la forma buscada (no una locución), ahora es esta forma
      unit = self.class.normalized_term(data["analyzed_unit"])
      data["analyzed_unit"] = form if unit.blank? || unit.casecmp?(cached_form)
    end
    term = find_or_capture(data)
    # tu re-búsqueda de la misma forma ya la atrapó #recycle; otra forma sí es otro encuentro
    meta = encounter_meta(lookup_key).merge("recycled_from" => cached.id, "model" => cached.meta["model"],
                                            "lemma_key" => cached.meta["lemma_key"])
    add_encounter(term, nil, data, meta)
  end

  # Solo "¿qué quiere decir?" sin oración ni pista de idioma: con oración manda la acepción.
  def lemma_recyclable?
    sense_lookup? && @params[:context_sentence].blank? && @params[:known_language_hint].blank?
  end

  # Lema + idiomas + modelo + prompt: lo que decide la respuesta sin oración.
  def lemma_key(key)
    parts = [ key, @user_language.language.name, @native_language&.name, AiDictionary.model, AiDictionary::PROMPT_FINGERPRINT ]
    Digest::SHA256.hexdigest(parts.join("\u0001"))
  end

  # La misma palabra en la misma oración ya se resolvió a una acepción, con cualquier nativo, modelo
  # o versión del prompt: se reusa esa acepción (traducida a tu nativo si hace falta), sin selector
  # ni llamada completa. Una acepción no caduca con el prompt, así que la oración tampoco. Lo que
  # explicaba ESTA oración (contextual_meaning) se conserva: la parte en idioma meta siempre, la de
  # tu idioma si quien la buscó primero tenía tu nativo. Se puede rechazar como cualquier reuso.
  def recycle_sense
    return nil unless sense_lookup? && @params[:context_sentence].present?

    key = sentence_key
    cached = AiResponse.where(question: nil).where("meta->>'sentence_key' = ?", key).where("meta ? 'sense_id'")
                       .order(created_at: :desc).first
    sense = Sense.live.find_by(id: cached&.meta&.dig("sense_id"))
    return nil if sense.nil?

    meta = { "recycled_from" => cached.id }
    data = sense.data_for(@params[:word_or_phrase], @native_language) || translate(sense, meta)
    return nil if data.nil?

    restore_context(data, cached)
    term = find_or_capture(data, sense)
    # tu re-clic en la misma oración: ni otro encuentro ni otro ejemplo
    own = term.ai_responses.find { |r| r.meta.is_a?(Hash) && r.meta["sentence_key"] == key }
    return Result.new(term, data, own) if own

    add_encounter(term, sense, data, encounter_meta(lookup_key).merge(meta).merge("sense_id" => sense.id, "reused_sense" => true))
  end

  def restore_context(data, cached)
    versions = %w[target_language_version]
    if cached.meta["native_language_id"] == @native_language&.id
      versions << "native_language_version"
      # la misma forma en la misma oración: su traducción vale igual (está en tu idioma)
      data["form_translation"] = cached.response_json["form_translation"]
    end
    versions.each do |version|
      source = cached.response_json.dig("meaning", version)
      target = data.dig("meaning", version)
      Sense::CONTEXT_FIELDS.each { |field| target[field] = source[field] } if source.is_a?(Hash) && target.is_a?(Hash)
    end
  end

  # Palabra + oración + idioma meta: lo que decide la acepción (no el nativo, el modelo ni el prompt).
  def sentence_key
    parts = [ self.class.normalized_term(@params[:word_or_phrase]).downcase,
              @params[:context_sentence].to_s.squish.downcase, @user_language.language_id ]
    Digest::SHA256.hexdigest(parts.join("\u0001"))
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
    { "lookup_key" => key, "sentence_key" => sentence_key, "native_language_id" => @native_language&.id,
      "searched_term" => @params[:word_or_phrase],
      "context_sentence" => @params[:context_sentence], "context_url" => @params[:context_url],
      "mode_hint" => @params[:mode_hint], "known_language_hint" => @params[:known_language_hint] }.compact
  end

  def rendered_gloss(result)
    gloss = result["short_gloss"] || {}
    [ gloss["disambiguator"].presence && "(#{gloss['disambiguator'].to_s.delete('()')})", gloss["translation"] ].compact.join(" ")
  end
end
