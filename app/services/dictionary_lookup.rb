# Consultar el diccionario de Coco: qué quiere decir esta palabra (en esta oración), explicada en
# este idioma. No sabe nada de listas, mazos ni progreso: eso es CaptureSearch, que llama a esta
# consulta y después anota la palabra en el recorrido de quien aprende (Michael, 2026-12-24: "el
# diccionario existe independiente del recorrido de cada uno"; coco-hq/decisions.md).
#
# Orden (#call), de lo más barato a lo más caro:
#   1. Reciclar: misma palabra + misma oración ya preguntada ⇒ la acepción o la respuesta guardada
#      (#recycle_sense, #recycle). Sin oración, también otra forma del mismo lema ("milagros" ⇒
#      "milagro") (#recycle_lemma).
#   2. Acepciones guardadas de los lemas de la palabra (Sense.candidates_for) ⇒ SensePicker elige.
#      Si elige una, se reusa (traducida a tu nativo si hace falta, SenseTranslator).
#   3. Si no: la llamada completa (AiDictionary), que dice el lema. Si ese lema tiene acepciones
#      que el selector no vio, elige de nuevo (#settle_sense); si no, nace una acepción nueva y
#      SenseDedupeJob revisa en segundo plano que no sea un duplicado.
# Diseño: coco-hq/docs/diccionario-por-acepciones.md.
#
# Lo que deja, haya o no captura: la AiResponse (el registro de la consulta, con quién preguntó, los
# idiomas, de dónde salió: generated / recycled / sense, y origin_response, la respuesta que
# escribió el contenido), la acepción nueva si nació, el par forma → lema y la oración como ejemplo
# de la acepción. La misma consulta otra vez de la misma persona (un re-clic) no deja otra.
class DictionaryLookup
  # data = la respuesta como se muestra; response = su AiResponse; own = ya era de esta persona
  # (un re-clic: no se registró nada nuevo); new_sense = la acepción que nació en esta consulta.
  Answer = Struct.new(:data, :sense, :response, :own, :new_sense, keyword_init: true)

  # language / native_language: Language. user: quien pregunta (nil = anónimo; todavía no se usa).
  # params: word_or_phrase (requerido), context_sentence, context_url, mode_hint
  #         ('meaning' | 'expression'), known_language_hint
  #         force_new_sense: true = "¿No es este sentido?": ni reciclar ni reusar acepción
  #         rejected_sense_id: la acepción que el usuario rechazó (la fusión lo tiene en cuenta)
  # saved_band: opcional, ->(texto, cabeza) { banda } que la cabeza adelantada debe respetar (la primera
  #         medición de la entrada de quien busca; lo da CaptureSearch).
  def initialize(language:, native_language:, params:, user: nil, saved_band: nil)
    @language = language
    @native_language = native_language
    @user = user
    @params = params.to_h.symbolize_keys
    @saved_band = saved_band
  end

  # "¿Qué onda?" y "qué onda" son el mismo término: fuera signos y espacios de los extremos.
  # Los acentos se quedan: "qué" y "que" pueden ser palabras distintas.
  def self.normalized_term(text)
    text.to_s.strip.gsub(/\A[¿¡"'«“\s]+|[?!.,;:"'»”\s]+\z/, "")
  end

  # Lanza AiDictionary::Error si la IA falla. on_head recibe la cabeza de la respuesta
  # (AiDictionary::HEAD_KEYS) en cuanto llega, antes del matiz; si se recicla o se reusa una
  # acepción, la respuesta completa ya está y no hay cabeza que adelantar. En "¿cómo digo?" llega con
  # la primera opción exact, y otra vez con cada una (AiDictionary.lookup).
  # record: ->(answer) que corre antes de SenseDedupeJob, para que lo que se guarde con la acepción
  # nueva (la entrada de CaptureSearch) ya exista si el job la fusiona.
  def call(on_head: nil, record: nil)
    return consult(on_head, record) if @params[:force_new_sense]

    SearchInFlight.run([ @user&.id, lookup_key ]) { consult(on_head, record) }.first
  end

  # Quien recibe una definición compartida la guarda: para el diccionario es otra consulta suya, con la
  # respuesta de quien la compartió y sin IA. Repetirlo da la misma. Sin lookup_key: la respuesta puede
  # ser de otro modelo o prompt, y no debe reciclarse como si fuera de hoy.
  def from_shared(shared)
    sense = shared.sense&.surviving
    mine = AiResponse.searches.where(user_id: @user.id).where("meta->>'shared_definition_id' = ?", shared.id.to_s).order(:id).last
    return Answer.new(data: mine.answer, sense: sense, response: mine, own: true) if mine

    source = shared.ai_response
    meta = encounter_meta(lookup_key).except("lookup_key")
                                     .merge(source&.meta.to_h.slice("model", "prompt", "mode_hint", "reused_sense", "existing_sense"))
                                     .merge("shared_definition_id" => shared.id, "recycled_from" => source&.id,
                                            "sense_id" => sense&.id).compact
    # sin add_example!: la oración es de quien la compartió, no un ejemplo tuyo
    response = AiResponse.create!(response_json: source ? source.answer(corrected: false) : shared.response_json,
                                  corrections: source ? source.corrections_for(@native_language) : [], meta: meta, user: @user,
                                  language: @language, native_language: @native_language, source: "recycled",
                                  origin_response: source&.origin)
    Answer.new(data: response.answer, sense: sense, response: response, own: false)
  end

  # Misma palabra, oración, idiomas, modo, pista, modelo y prompt ⇒ misma respuesta.
  def lookup_key
    parts = [
      self.class.normalized_term(@params[:word_or_phrase]).downcase,
      @params[:context_sentence].to_s.squish.downcase,
      @language.name, @native_language&.name,
      @params[:mode_hint].presence || "meaning", @params[:known_language_hint].to_s,
      AiDictionary.model, AiDictionary::PROMPT_FINGERPRINT
    ]
    Digest::SHA256.hexdigest(parts.join("\u0001"))
  end

  private

  def consult(on_head, record)
    answer = search(on_head)
    record&.call(answer)
    # al final, con todo ya guardado: si el job fusiona antes, lo movería a una acepción borrada.
    # ¿Ya existía con otras palabras?
    SenseDedupeJob.perform_later(@new_sense.id, @params[:rejected_sense_id], @params[:context_sentence]) if @new_sense
    answer
  end

  # Las acepciones solo existen para "¿qué quiere decir?" en el idioma meta: una búsqueda
  # "¿cómo digo?" o en otro idioma no es una acepción del diccionario.
  def sense_lookup?
    @params[:mode_hint].to_s != "expression"
  end

  def search(on_head)
    key = lookup_key
    unless @params[:force_new_sense]
      settled = settled_searches
      unless settled == :contested
        recycled = (recycle_sense(settled) if settled) || recycle(key) || recycle_lemma
        return recycled if recycled
      end

      picked, picker_meta = pick_sense
      if picked
        reused = picked.data_for(@params[:word_or_phrase], @native_language) || translate(picked, picker_meta)
        return reuse(picked, reused, key, picker_meta) if reused
        # si la traducción falló, contesta la llamada completa; la acepción sigue sin ese nativo
      end
    end

    result = AiDictionary.lookup(
      word_or_phrase: @params[:word_or_phrase],
      context_sentence: @params[:context_sentence],
      target_language: @language.name,
      native_language: @native_language&.name,
      known_language_hint: @params[:known_language_hint],
      mode_hint: @params[:mode_hint],
      &(on_head && ->(head) { on_head.call(with_saved_band(head, picker_meta)) })
    )

    data = result.data
    lemma = learn_lemma(data)
    sense, picker_meta = settle_sense(data, lemma, picker_meta, picked)
    # Cada consulta deja su AiResponse con SU contexto, aunque la palabra ya se hubiera buscado: es
    # un encuentro nuevo en el mundo real y la respuesta explica ESTA oración.
    meta = result.meta.merge(encounter_meta(key)).merge("prompt" => AiDictionary::PROMPT_FINGERPRINT).merge(picker_meta || {})
    meta["sense_id"] = sense.id if sense
    # "¿No es este sentido?": la búsqueda rechazada se borra, así que el rechazo queda anotado aquí
    meta["rejected_sense_id"] = rejected_sense.id if rejected_sense
    if sense && sense == rejected_sense
      meta["only_sense"] = true
      data = keep_rejected(sense, data)
    end
    meta["lemma_key"] = lemma_key(lemma.key) if lemma && lemma_recyclable?
    # la llamada completa acabó en una acepción que ya estaba (el selector tardío, o el traductor caído): la
    # eligió el selector, así que se puede rechazar como cualquier reuso (AiResponse#rejectable?)
    landed = sense && sense != @new_sense && !meta["only_sense"]
    meta["existing_sense"] = true if landed
    answer = log(sense, data, meta, source: "generated")
    # y se devuelve lo que enseñará su página (la acepción guardada), no el texto recién generado
    answer.data = answer.response.answer if landed
    answer
  end

  # La cabeza (búsqueda en dos tiempos) con la banda guardada en la entrada de quien busca: la
  # primera medición gana (CaptureSearch#find_or_capture), y sin esto la cabeza mostraría la banda
  # nueva y la página completa la guardada. Solo para la entrada sin acepción: con oración, la
  # llamada completa termina en una acepción nueva (entrada nueva, la banda nueva vale), salvo si el
  # selector falló.
  def with_saved_band(head, picker_meta)
    return head if @saved_band.nil? || @params[:force_new_sense].present?
    return head if sense_lookup? && @params[:context_sentence].present? && !picker_meta.to_h.key?("picker_error")

    lemma = head["lemma"].presence if head["detected_case"] == "target_language"
    text = self.class.normalized_term(lemma || head["analyzed_unit"].presence || @params[:word_or_phrase])
    saved = @saved_band.call(text, head)
    saved ? head.merge("frequency_level" => saved) : head
  end

  def pick_sense
    return [ nil, nil ] unless sense_lookup?

    candidates = Sense.candidates_for(@params[:word_or_phrase], language: @language, context: @params[:context_sentence])
    return [ nil, { "picker_candidates" => [] } ] if candidates.empty?

    picked, meta, @picker_note = SensePicker.pick_sense(word: @params[:word_or_phrase], context: @params[:context_sentence],
                                                  candidates: candidates, native_language: @native_language)
    meta = meta.merge("picker_prompt" => SensePicker::PICK_SENSE_PROMPT_FINGERPRINT) if meta&.key?("picker_model")
    [ picked, meta ]
  end

  # El lema que dijo la IA ("correr" para "corriste"). El par forma → lema se aprende: la próxima
  # vez esa forma ya encuentra las acepciones del lema antes de la llamada completa. Así se tapan
  # solos los huecos de la lista sembrada ("dámelo", jerga). Sin lema (una oración entera, no una
  # entrada de diccionario) no hay lema ni acepción: la entrada es lo buscado.
  def learn_lemma(data)
    return nil unless sense_lookup? && data["detected_case"] == "target_language"
    return nil if Lemma.key_for(data["lemma"]).blank?

    lemma = Lemma.for!(@language, data["lemma"])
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
    # el traductor falló y contestó la llamada completa: la acepción es la elegida, solo si habla del
    # mismo lema (si analizó otra cosa, "qué onda" en vez de "onda", sigue abajo). Su parte nativa NO se
    # guarda: traduce sus propios ejemplos, no los de la acepción. Esta consulta se muestra con su copia
    # (AiResponse#answer) y la próxima búsqueda vuelve a intentar la traducción.
    return [ picked, picker_meta ] if picked&.lemma_id == lemma.id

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
      if sense
        translate(sense, picker_meta) # sus ejemplos, no los de esta respuesta; si falla, se queda sin ella
        return [ sense, picker_meta ]
      end

      known_new &&= late_meta["picker_choice"] == 0
    end
    return [ nil, picker_meta.presence ] unless known_new

    [ record_sense(data, lemma), picker_meta.presence ]
  end

  # La acepción rechazada ("¿No es este sentido?"), viva: si ya se fusionó, aquella en la que quedó.
  def rejected_sense
    return @rejected_sense if defined?(@rejected_sense)

    @rejected_sense = (Sense.find_by(id: @params[:rejected_sense_id])&.surviving if @params[:rejected_sense_id])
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

  def record_sense(data, lemma)
    @new_sense = Sense.record!(data: data, lemma: lemma, native_language: @native_language)
  end

  # La acepción todavía no está en tu idioma nativo: se traduce (SenseTranslator, barato) en vez de
  # regenerarla. Devuelve la respuesta lista para mostrar, o nil si falló.
  def translate(sense, picker_meta)
    picker_meta.merge!(SenseTranslator.ensure!(sense, @native_language))
    sense.data_for(@params[:word_or_phrase], @native_language)
  rescue StandardError => e
    Rails.logger.warn("SenseTranslator falló, la acepción #{sense.id} sigue sin ese nativo: #{e.class}: #{e.message}")
    Rails.error.report(e, handled: true)
    nil
  end

  # La acepción ya estaba: se muestra sin llamar a la IA completa y esta oración se suma como ejemplo,
  # con la traducción de la forma buscada, que no está en la acepción ("fui" → "I went").
  def reuse(sense, data, key, picker_meta)
    if @picker_note
      data["meaning"]["target_language_version"]["contextual_meaning"] = @picker_note["target"]
      data["meaning"]["native_language_version"]["contextual_meaning"] = @picker_note["native"]
      data["form_translation"] = @picker_note["form"]
    end
    log(sense, data, encounter_meta(key).merge(picker_meta).merge("sense_id" => sense.id, "reused_sense" => true),
        source: "sense", origin: sense.origin_response)
  end

  # El registro de la consulta (AiResponse, sin entrada: CaptureSearch la pega después) y la oración
  # como ejemplo de la acepción.
  #
  # origin: la respuesta que escribió el contenido. Su modelo y prompt se copian: si esa consulta se
  # borra (con su entrada), se sigue sabiendo quién escribió esto.
  # content_id: el contenido de Consumir donde tocaste la palabra (ya validado por el controlador).
  # copy / corrections: al reciclar un encuentro corregido, la copia sin corregir y las correcciones que hereda.
  def log(sense, data, meta, source:, origin: nil, copy: data, corrections: [])
    meta = meta.merge({ "origin_model" => origin.meta["model"], "origin_prompt" => origin.meta["prompt"] }.compact) if origin
    response = AiResponse.create!(question: nil, response_json: copy, corrections: corrections, meta: meta, user: @user, language: @language,
                                  native_language: @native_language, source: source, origin_response: origin,
                                  content_id: @params[:content_id])
    # sin usuario (consulta anónima) la oración no se vuelve ejemplo: nadie respondería por ella
    sense&.add_example!(user: @user, sentence: @params[:context_sentence], context_url: @params[:context_url],
                        ai_response: response, native_language: @native_language) if @user
    Answer.new(data: data, sense: sense, response: response, own: false, new_sense: @new_sense)
  end

  # La misma consulta de la misma persona, resuelta a la misma acepción y explicada en el mismo
  # idioma, ya está registrada (un re-clic): ni otro registro ni otro ejemplo. En otro idioma sí es
  # otra (la misma palabra para un amigo hispanohablante y para uno francés). Si la tuya quedó vacía, no
  # cuenta: se registra otra con la buena. field: lookup_key o sentence_key.
  def own_response(field, key, sense)
    return nil if @user.nil?

    AiResponse.searches.where(user_id: @user.id, native_language_id: @native_language&.id).where("meta->>? = ?", field, key).order(:created_at, :id)
              .select { |response| response.meta["sense_id"] == sense&.id && usable?(response) }.last
  end

  # Reciclaje: misma palabra + mismo contexto (+ mismos idiomas, pistas, modelo y prompt) ⇒ la
  # respuesta sería la misma, así que se devuelve la guardada sin llamar a la IA: gratis e
  # instantáneo. Vale entre usuarios: la respuesta no depende de quién pregunta, solo de la llave.
  # Contexto distinto ⇒ se vuelve a preguntar: otro contexto puede ser otro sentido ("banco").
  def recycle(key)
    cached = recyclable("lookup_key", key)
    return nil if cached.nil?

    sense = Sense.find_by(id: cached.meta["sense_id"])
    own = own_response("lookup_key", key, sense)
    return Answer.new(data: own.answer, sense: sense, response: own, own: true) if own

    meta = encounter_meta(key).merge("recycled_from" => cached.id, "model" => cached.meta["model"])
    meta["sense_id"] = sense.id if sense
    log(sense, cached.answer, meta, source: "recycled", origin: cached.origin,
        copy: cached.answer(corrected: false), corrections: cached.corrections)
  end

  # La última respuesta con esa llave (lookup_key o lemma_key) que se puede volver a dar. No:
  #   - una donde el selector eligió la acepción (AiResponse#rejectable?): si el selector se equivocó, el otro usuario recibiría el error
  #     sin el "¿No es este sentido?" (y sin pasar por el selector);
  #   - una sin acepción porque el selector falló: se le vuelve a preguntar, o la falla de un momento
  #     quedaría para siempre;
  #   - una vacía (DictionaryAnswer), de antes de que dejaran de guardarse.
  def recyclable(field, key)
    AiResponse.searches.where("meta->>? = ?", field, key)
              .where("NOT jsonb_exists_any(meta, ARRAY['reused_sense', 'existing_sense'])")
              .where("meta ? 'sense_id' OR NOT jsonb_exists_any(meta, ARRAY['picker_error', 'late_picker_error'])")
              .order(created_at: :desc).limit(5).find { |response| usable?(response) }
  end

  # Lo que se va a mostrar de ella (con la acepción de hoy), no su copia
  def usable?(response)
    DictionaryAnswer.new(response.answer).usable?
  end

  # Sin oración, la respuesta es la del lema (su sentido principal), no la de la forma: "milagros"
  # y "Milagro" dan la misma. Se recicla la última respuesta sin oración de ese lema (mismos idiomas,
  # modelo y prompt, como #recycle) si la forma lleva a un solo lema: "fui" (ir, ser) o "como"
  # (comer, como) vuelven a preguntar. Lo único de la forma es form_translation ("miracles"): no se
  # sabe sin preguntar, así que se omite.
  def recycle_lemma
    return nil unless lemma_recyclable?

    lemmas = Lemma.possible_for(@params[:word_or_phrase], language: @language).limit(2).to_a
    return nil unless lemmas.one?

    cached = recyclable("lemma_key", lemma_key(lemmas.first.key))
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
    # tu re-búsqueda de la misma forma ya la atrapó #recycle; otra forma sí es otro encuentro
    meta = encounter_meta(lookup_key).merge("recycled_from" => cached.id, "model" => cached.meta["model"],
                                            "lemma_key" => cached.meta["lemma_key"])
    log(nil, data, meta, source: "recycled", origin: cached.origin)
  end

  # Solo "¿qué quiere decir?" sin oración ni pista de idioma: con oración manda la acepción.
  def lemma_recyclable?
    sense_lookup? && @params[:context_sentence].blank? && @params[:known_language_hint].blank?
  end

  # Lema + idiomas + modelo + prompt: lo que decide la respuesta sin oración.
  def lemma_key(key)
    parts = [ key, @language.name, @native_language&.name, AiDictionary.model, AiDictionary::PROMPT_FINGERPRINT ]
    Digest::SHA256.hexdigest(parts.join("\u0001"))
  end

  # Las búsquedas que ya resolvieron esta palabra en esta oración, todas a la MISMA acepción viva (la última
  # primero). nil si no hay ninguna.
  #
  # Primero mandan las tuyas: lo que decidió otra persona no cambia la palabra que ya estás aprendiendo. Si
  # las de otros no se ponen de acuerdo, o la única salió de un "¿No es este sentido?", :contested: decide el
  # selector, como en una oración nueva. El rechazo de alguien es una opinión, no la regla para los que
  # vienen después (Michael, 26/12/2026).
  def settled_searches
    return nil unless sense_lookup? && @params[:context_sentence].present?

    rows = AiResponse.searches.where("meta->>'sentence_key' = ?", sentence_key).where("meta ? 'sense_id'").order(created_at: :desc, id: :desc).to_a
    live = Sense.live.where(id: rows.map { |row| row.meta["sense_id"] }).ids.to_set
    rows.select! { |row| live.include?(row.meta["sense_id"]) }
    return nil if rows.empty?

    mine = rows.find { |row| row.user_id == @user.id } if @user
    return rows.select { |row| row.meta["sense_id"] == mine.meta["sense_id"] } if mine

    rejected = Sense.where(id: rows.filter_map { |row| row.meta["rejected_sense_id"] }).map { |sense| sense.surviving.id }
    (rows.map { |row| row.meta["sense_id"] } + rejected).uniq.one? ? rows : :contested
  end

  # La misma palabra en la misma oración ya se resolvió a una acepción, con cualquier nativo, modelo
  # o versión del prompt: se reusa esa acepción (traducida a tu nativo si hace falta), sin selector
  # ni llamada completa. Una acepción no caduca con el prompt, así que la oración tampoco. Lo que
  # explicaba ESTA oración (contextual_meaning) se conserva: la parte en idioma meta siempre, la de
  # tu idioma si alguien con tu nativo ya la buscó (de esa búsqueda se toma, aunque no sea la última).
  # Se puede rechazar como cualquier reuso.
  def recycle_sense(settled)
    cached = settled.find { |row| row.native_language_id == @native_language&.id } || settled.first
    sense = Sense.find(cached.meta["sense_id"])

    meta = { "recycled_from" => cached.id }
    data = sense.data_for(@params[:word_or_phrase], @native_language) || translate(sense, meta)
    return nil if data.nil?

    # tu re-clic en la misma oración: ni otro encuentro ni otro ejemplo, y con lo que dice TU fila (sus
    # correcciones pueden no estar en la última de otra persona)
    own = own_response("sentence_key", sentence_key, sense)
    return Answer.new(data: restore_context(data, own, own.encounter), sense: sense, response: own, own: true) if own

    log(sense, restore_context(data, cached, cached.encounter),
        encounter_meta(lookup_key).merge(meta).merge("sense_id" => sense.id, "reused_sense" => true),
        source: "sense", origin: sense.origin_response,
        copy: restore_context(data, cached, cached.response_json), corrections: cached.corrections_for(@native_language))
  end

  # data con lo que `cached` decía de esta oración: seen = cached.encounter (con sus correcciones, lo que
  # se muestra) o su response_json (sin ellas, lo que se guarda).
  def restore_context(data, cached, seen)
    data = data.deep_dup
    # la unidad tal como está en esta oración ("had his car stolen"); la acepción solo sabe su lema
    data["analyzed_unit"] = seen["analyzed_unit"].presence || data["analyzed_unit"]
    versions = %w[target_language_version]
    if cached.native_language_id == @native_language&.id
      versions << "native_language_version"
      # la misma forma en la misma oración: su traducción vale igual (está en tu idioma)
      data["form_translation"] = seen["form_translation"]
    end
    versions.each do |version|
      source = seen.dig("meaning", version)
      target = data.dig("meaning", version)
      Sense::CONTEXT_FIELDS.each { |field| target[field] = source[field] } if source.is_a?(Hash) && target.is_a?(Hash)
    end
    data
  end

  # Palabra + oración + idioma meta: lo que decide la acepción (no el nativo, el modelo ni el prompt).
  def sentence_key
    parts = [ self.class.normalized_term(@params[:word_or_phrase]).downcase,
              @params[:context_sentence].to_s.squish.downcase, @language.id ]
    Digest::SHA256.hexdigest(parts.join("\u0001"))
  end

  def encounter_meta(key)
    { "lookup_key" => key, "sentence_key" => sentence_key, "native_language_id" => @native_language&.id,
      "searched_term" => @params[:word_or_phrase],
      "context_sentence" => @params[:context_sentence], "context_url" => @params[:context_url],
      "mode_hint" => @params[:mode_hint], "known_language_hint" => @params[:known_language_hint] }.compact
  end
end
