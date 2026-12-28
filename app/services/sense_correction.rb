# Corregir el texto de una acepción mala, sin que cambie el sentido, y poder deshacerlo
# (coco-hq/docs/definiciones-vivas.md; Michael, 2026-12-25). La prueba para publicar una: quien ayer
# contestó bien la carta, ¿hoy la contestaría bien por la misma razón? Si no, es otra acepción y no va aquí.
#
# Qué cambia: la acepción y sus traducciones (las pantallas las leen en vivo, AiResponse#answer), el
# gloss de la lista y el texto de las cartas que nadie editó. Si hace falta, también lo que la IA
# interpretó de un encuentro (encounters), sin tocar el encuentro.
# Qué nunca cambia: la oración, la fuente, las notas, el progreso, los repasos, las cartas editadas, los
# links compartidos y response_json (lo que se mostró ese día).
#
# `bin/rails senses:correct` y `senses:undo` la muestran antes de escribir (lib/tasks/senses.rake).
class SenseCorrection
  class Refused < StandardError; end

  ENCOUNTER_FIELDS = AiResponse::ENCOUNTER_FIELDS

  attr_reader :sense

  # data / translations ({ native_language_id => data }): el texto nuevo, con la forma en que se guarda.
  # lemma: el que se revisó. digest: SenseCorrection.digest del texto que se revisó; si la acepción cambió
  # desde entonces, no se publica. encounters: { ai_response_id => { campo => texto } } (ENCOUNTER_FIELDS).
  def initialize(sense:, lemma:, digest:, data:, translations:, reason:, encounters: {})
    @sense, @lemma, @digest, @reason = sense, lemma, digest, reason
    @after = { "data" => data, "translations" => translations.transform_keys(&:to_s) }
    @encounters = encounters.transform_keys(&:to_i)
  end

  # Lo que dice hoy, con la forma de before / after.
  def self.content(sense)
    { "data" => sense.data, "translations" => sense.translations.reload.to_h { |t| [ t.native_language_id.to_s, t.data ] } }
  end

  # Huella corta de ese texto; el orden de las claves no cuenta (jsonb no lo conserva).
  def self.digest(sense)
    sorted = ->(value) { value.is_a?(Hash) ? value.sort.map { |k, v| [ k, sorted.(v) ] } : value.is_a?(Array) ? value.map(&sorted) : value }
    Digest::SHA256.hexdigest(sorted.(content(sense)).to_json).first(12)
  end

  # Lo que cambiaría, sin escribir: { before, after, cards, entries, edited (ids de las que no se tocan),
  # encounters (lo que la IA dijo de cada búsqueda), copies (otras búsquedas de esa misma oración que
  # dicen lo mismo y no están en la lista) }.
  # Lanza Refused si no se puede publicar.
  def plan
    check!
    before = self.class.content(sense)
    encounters = AiResponse.where(id: @encounters.keys).order(:id).filter_map do |response|
      self.class.encounter_change(response, response.corrections + [ { "fields" => @encounters[response.id] } ])
    end
    { "before" => before, "after" => @after, **self.class.dependents(sense, before, @after),
      "encounters" => encounters, "copies" => copies(encounters) }
  end

  # Todo o nada. Devuelve la SenseRevision.
  def publish!
    sense.with_lock do
      changes = plan
      revision = self.class.write!(sense, changes, reason: @reason)
      AiResponse.where(id: @encounters.keys).lock.each do |response|
        response.update!(corrections: response.corrections + [ { "revision_id" => revision.id, "fields" => @encounters[response.id] } ])
      end
      revision
    end
  end

  # Volver a lo que decía. Una carta vuelve a su texto de antes solo si sigue exactamente como la dejó la
  # corrección: si su dueño la editó después, se queda con su edición. Las que se hicieron después de la
  # corrección con el texto corregido también se corrigen; las demás no se tocan.
  def self.plan_undo(revision)
    sense = revision.sense
    raise Refused, "la revisión #{revision.id} es un deshacer; para volver, publica otra corrección" if revision.undoes_id
    raise Refused, "la revisión #{revision.id} ya se deshizo" if SenseRevision.exists?(undoes_id: revision.id)
    raise Refused, "la acepción #{sense.id} se fusionó en la #{sense.merged_into_id}" if sense.merged_into_id

    now = content(sense)
    # una traducción a otro nativo que llegó después (SenseTranslator) salió del texto corregido: se quita y
    # se vuelve a hacer cuando alguien la pida
    same = now["data"] == revision.after["data"] && revision.after["translations"].all? { |native, data| now["translations"][native] == data }
    raise Refused, "la acepción #{sense.id} cambió después de la revisión #{revision.id}: deshaz primero la última" unless same

    recorded = revision.cards.index_by { |card| card["id"] }
    back = Flashcard.where(id: recorded.keys).filter_map do |card|
      change = recorded[card.id]
      { "id" => card.id, "before" => change["after"], "after" => change["before"] } if [ card.front, card.back ] == change["after"]
    end
    # las de después, y las que corrigió pero ya llevan otro frente generado (el paso al significado completo, 27/12/2026)
    pending = recorded.keys - back.map { |card| card["id"] }
    later = dependents(sense, now, revision.before) { |card| card.created_at > revision.created_at || pending.include?(card.id) }
    encounters = corrected_by(revision).order(:id).filter_map do |response|
      encounter_change(response, response.corrections.reject { |correction| correction["revision_id"] == revision.id })
    end
    { "before" => now, "after" => revision.before, "cards" => back + later["cards"], "entries" => later["entries"],
      "edited" => (pending - later["cards"].map { |card| card["id"] }) | later["edited"], "encounters" => encounters, "copies" => [] }
  end

  # Las búsquedas que llevan esa corrección: las que se corrigieron y las que las reciclaron después.
  def self.corrected_by(revision)
    AiResponse.where("corrections @> ?", [ { revision_id: revision.id } ].to_json)
  end

  # Qué campos de esa búsqueda cambiarían con esas correcciones: { id, sentence, fields => { campo => [antes, después] } }.
  def self.encounter_change(response, corrections)
    before = AiResponse.encounter_fields(response.encounter)
    after = AiResponse.encounter_fields(response.dup.tap { |copy| copy.corrections = corrections }.encounter)
    fields = before.to_h { |field, text| [ field, [ text, after[field] ] ] }.reject { |_, (old, new)| old == new }
    { "id" => response.id, "sentence" => response.meta["context_sentence"], "fields" => fields } if fields.any?
  end

  def self.undo!(revision, reason:)
    revision.sense.with_lock do
      undone = write!(revision.sense, plan_undo(revision), reason: reason, undoes: revision)
      corrected_by(revision).lock.each do |response|
        response.update!(corrections: response.corrections.reject { |correction| correction["revision_id"] == revision.id })
      end
      undone
    end
  end

  # Las cartas y entradas que siguen con el texto que generaba `before`, y con cuál quedarían. Una carta
  # que no coincide es de quien la editó: va en "edited" y no se toca. Con bloque, solo las cartas que diga.
  def self.dependents(sense, before, after)
    cards, entries, edited = [], [], []
    sense.captured_terms.includes(:ai_responses, :flashcards).find_each do |term|
      searches = term.ai_responses.select { |response| response.question.nil? && response.meta["sense_id"] == sense.id }.sort_by(&:created_at)
      native = searches.first&.native_language_id
      next if native.nil?

      # lo que esa entrada pudo generar: el texto de hoy, o la copia de cuando se buscó
      old = [ parts(before, native), *searches.map { |search| [ Sense.target_part(search.response_json), Sense.native_part(search.response_json) ] } ].compact
      new = parts(after, native) or next

      glosses = old.map { |part| gloss(*part) }
      if glosses.include?(term.translation) && gloss(*new) != term.translation
        entries << { "id" => term.id, "before" => term.translation, "after" => gloss(*new) }
      end
      term.flashcards.each do |card|
        next if block_given? && !yield(card)

        text = [ card.front, card.back ]
        next edited << card.id if old.none? { |part| texts(card, *part).include?(text) }

        # la carta de frase enseña ESA oración: si ya no está en el texto nuevo, se queda como está
        fresh = texts(card, *new).find { |_, back| back == card.back }
        cards << { "id" => card.id, "before" => text, "after" => fresh } if fresh && fresh.first.present? && fresh != text
      end
    end
    { "cards" => cards, "entries" => entries, "edited" => edited }
  end

  def self.write!(sense, changes, reason:, undoes: nil)
    sense.rewrite!(data: changes["after"]["data"], translations: changes["after"]["translations"])
    # con la fila bloqueada y otra vez a prueba: si alguien la editó en este instante, su edición manda
    applied = changes["cards"].select do |change|
      card = Flashcard.lock.find_by(id: change["id"])
      card && [ card.front, card.back ] == change["before"] && card.update!(front: change["after"][0], back: change["after"][1])
    end
    changes["entries"].each { |change| CapturedTerm.where(id: change["id"], translation: change["before"]).update_all(translation: change["after"]) }
    SenseRevision.create!(sense: sense, undoes: undoes, reason: reason, before: changes["before"], after: changes["after"],
                          cards: applied, entries: changes["entries"])
  end

  # [parte en idioma meta, parte de ese nativo], o nil si no está traducida
  def self.parts(content, native)
    translation = content["translations"][native.to_s]
    [ content["data"], translation ] if translation
  end

  def self.gloss(data, native)
    CaptureSearch.rendered_gloss("short_gloss" => { "disambiguator" => data.dig("short_gloss", "disambiguator"), "translation" => native["gloss_translation"] })
  end

  # Los [frente, dorso] que ese texto da para esa carta (los mismos que FlashcardCandidates). Una Definición
  # de antes del 27/12/2026 puede llevar la seña corta al frente: se reconoce, y queda con el significado.
  def self.texts(card, data, native)
    term = card.captured_term.term
    case card.card_type
    when "definition"
      full = CardHints.new(card).blank_definition(data.dig("meaning", "target_language_version", "primary_meaning"))
      [ full, data.dig("short_gloss", "disambiguator") ].compact_blank.map { |front| [ front, term ] }
    when "term_translation" then [ [ native["gloss_translation"], term ] ]
    else
      sentences = Array(data.dig("meaning", "target_language_version", "example_sentences")).map { |example| example["sentence"] }
      Array(native["example_translations"]).first(sentences.size).zip(sentences)
    end
  end
  private_class_method :parts, :gloss, :texts

  private

  # Quien recicló una búsqueda antes de corregirla tiene la misma nota mala en su fila: se avisa, para
  # agregarla a la lista.
  def copies(encounters)
    encounters.flat_map do |change|
      key = AiResponse.find(change["id"]).meta["sentence_key"]
      AiResponse.where("meta->>'sentence_key' = ?", key).where("meta->>'sense_id' = ?", sense.id.to_s).where.not(id: @encounters.keys)
                .select { |other| (AiResponse.encounter_fields(other.encounter).to_a & change["fields"].map { |field, (old, _)| [ field, old ] }).any? }.map(&:id)
    end.uniq.sort
  end

  def check!
    raise Refused, "la acepción #{sense.id} se fusionó en la #{sense.merged_into_id}" if sense.merged_into_id
    raise Refused, "falta el motivo" if @reason.blank?
    raise Refused, "el lema es «#{sense.lemma_text}», no «#{@lemma}»: otro lema es otra acepción" if Lemma.key_for(@lemma) != sense.lemma.key

    now = self.class.content(sense)
    raise Refused, "la acepción #{sense.id} ya dice eso" if now == @after && @encounters.empty?
    raise Refused, "la acepción #{sense.id} cambió desde que se revisó (#{self.class.digest(sense)}, no #{@digest})" if self.class.digest(sense) != @digest

    check_shape!(now)
    ids = AiResponse.where(id: @encounters.keys).where("meta->>'sense_id' = ?", sense.id.to_s).pluck(:id)
    raise Refused, "las búsquedas #{@encounters.keys - ids} no son de la acepción #{sense.id}" if ids.size != @encounters.size

    unknown = @encounters.values.flat_map(&:keys).uniq - ENCOUNTER_FIELDS
    raise Refused, "campos de encuentro desconocidos: #{unknown.join(', ')}" if unknown.any?
  end

  # Cada nativo que ya la tiene necesita su traducción nueva: media corrección mostraría dos textos distintos.
  def check_shape!(now)
    raise Refused, "faltan o sobran traducciones: tiene #{now['translations'].keys}, llegaron #{@after['translations'].keys}" if now["translations"].keys.sort != @after["translations"].keys.sort

    data = @after["data"]
    version = data.dig("meaning", "target_language_version").to_h
    raise Refused, "falta la seña o el significado" if data.dig("short_gloss", "disambiguator").blank? || version["primary_meaning"].blank?

    @after["translations"].each_value do |native|
      raise Refused, "falta la traducción o el significado traducido" if native["gloss_translation"].blank? || native["primary_meaning"].blank?
      raise Refused, "cada ejemplo necesita su traducción" if Array(native["example_translations"]).compact_blank.size != Array(version["example_sentences"]).size
    end
    unknown = (data.keys - now["data"].keys) + @after["translations"].flat_map { |id, native| native.keys - now["translations"][id].keys }
    raise Refused, "campos que la acepción no tiene: #{unknown.join(', ')}" if unknown.any?
  end
end
