# Dado un CapturedTerm, propone las cartas que se pueden sacar de él.
#
# CERO llamadas a la IA: todo sale del response_json que ya se guardó al buscar. Crear una carta
# es instantáneo y gratis. Esa es justamente la razón de que los tipos de carta sean fijos —
# si hicieran falta decisiones caras, habría que volver a llamar al modelo.
#
# El usuario elige UNA de las candidatas en el modal (ver coco-hq/archive/VERSION1_TASKS.md sección 4).
class FlashcardCandidates
  # Devuelve un array de hashes {card_type, front, back, extra} — listos para crear una Flashcard.
  def self.for(captured_term)
    data = initial_response(captured_term)
    return [] if data.blank?

    case data['detected_case']
    when 'target_language' then from_target(captured_term, data)
    when 'native_language' then from_native(captured_term, data)
    else [] # other_language / unrecognizable: no hay material para una carta
    end
  end

  # El término está en idioma meta ("¿qué quiere decir X?"): hasta 3 candidatas.
  def self.from_target(captured_term, data)
    gloss = data['short_gloss'] || {}
    term = captured_term.term
    return sentence_card(term, gloss) if sentence?(data)

    cards = []

    # 1. definition — frente: la seña monolingüe en meta. La traducción ya no va debajo: es la
    # segunda pista al estudiar (CardHints).
    # Se usa el disambiguator y NO primary_meaning: el disambiguator ya está escrito corto
    # (≤ 8 palabras por el punto 8 del prompt), o sea ya es material de frente de carta;
    # primary_meaning es un párrafo de diccionario.
    if gloss['disambiguator'].present?
      cards << {
        card_type: 'definition',
        front: gloss['disambiguator'],
        back: term,
        extra: {}
      }
    end

    # 2. term_translation — frente: solo la traducción al nativo.
    # OJO: ambigua cuando la traducción inversa no es única ("muffled, dull" → amortiguado /
    # apagado / sordo). Hoy se ofrece igual y el usuario decide; el campo `reverse_lookup`
    # del prompt (pendiente) es lo que permitiría filtrarla automáticamente.
    if gloss['translation'].present?
      cards << { card_type: 'term_translation', front: gloss['translation'], back: term, extra: {} }
    end

    # 3. phrase_translation — frente: la oración en nativo, dorso: la misma en meta.
    # Se prefiere la MÁS CORTA de las que contienen el término (ver pick_example).
    example = pick_example(data, term)
    if example
      cards << {
        card_type: 'phrase_translation',
        front: example['translation'],
        back: example['sentence'],
        extra: {}
      }
    end

    cards
  end

  # El término está en idioma nativo ("¿cómo digo X?"): una carta por opción, en el orden de
  # translation_options (de más a menos recomendada), y el índice es el de la opción: el "+ Carta"
  # de cada fila (CardsController#option, toDeck en la extensión) toma la suya.
  # Con oración (Michael, 2026-11-09): frente = tu oración tal cual la escribiste, dorso = la misma
  # oración en el idioma meta con ESTA opción (sentence_in_target, ya viene en la respuesta). La
  # oración lleva el matiz; es aprender en contexto. Sin oración: frente = la traducción de ESA
  # opción ("to play fight"), no lo que buscaste: con sinónimos, es lo que dice cuál de todas es.
  # La nota de uso y la traducción de la opción NO se ven en el frente: son pistas (CardHints).
  # extra["option"] = la opción, para marcar la fila como hecha (TermSummary.option_phrases).
  def self.from_native(captured_term, data)
    sentence = initial_record(captured_term)&.meta.to_h['context_sentence'].presence || captured_term.context.presence
    Array(data['translation_options']).filter_map do |option|
      next if option['target_phrase'].blank?

      extra = { 'hint' => option['usage_note_native_lang'].presence, 'option' => option['target_phrase'] }.compact
      if sentence && option['sentence_in_target'].present?
        { card_type: 'phrase_translation', front: sentence.strip, back: option['sentence_in_target'], extra: extra }
      else
        { card_type: 'term_translation', front: option['native_translation'].presence || captured_term.term,
          back: option['target_phrase'], extra: extra }
      end
    end
  end

  # Una oración entera (o un trozo libre de oración) no es entrada de diccionario: la IA deja lemma
  # en null y su disambiguator es una nota ("a full sentence, not a dictionary entry"), no material
  # de frente (Paco, 2026-11-10: la carta de "I didn't come prepared" salió con esa nota de frente).
  # Una sola carta de traducción: frente = la oración en tu idioma, dorso = la oración que buscaste.
  def self.sentence_card(term, gloss)
    return [] if gloss['translation'].blank?

    [ { card_type: 'phrase_translation', front: gloss['translation'], back: term, extra: {} } ]
  end

  # lemma null en una búsqueda en idioma meta = oración o trozo libre. Las respuestas de antes de
  # que existiera el campo no traen la clave: esas no cuentan como oración.
  def self.sentence?(data)
    data['detected_case'] == 'target_language' && data.key?('lemma') && data['lemma'].nil?
  end

  # La frase más SIMPLE disponible, y "simple" se aproxima por "corta" — sin pedirle nada más
  # a la IA. Una carta de producción con una oración larga mide varias cosas a la vez y se falla
  # por cualquiera de ellas; la corta mide el término.
  # Se filtra primero a las que contienen el término (una frase que no lo contiene no lo enseña)
  # y solo si ninguna lo contiene se cae al conjunto completo.
  def self.pick_example(data, term)
    examples = data.dig('meaning', 'target_language_version', 'example_sentences') ||
               data.dig('meaning', 'native_language_version', 'example_sentences') || []
    valid = examples.select { |ex| ex['sentence'].present? && ex['translation'].present? }
    con_termino = valid.select { |ex| ex['sentence'].to_s.downcase.include?(term.to_s.downcase) }
    (con_termino.presence || valid).min_by { |ex| ex['sentence'].to_s.length }
  end

  # la definición inicial (question: nil); los follow-ups del botón "?" no generan cartas
  def self.initial_response(captured_term)
    initial_record(captured_term)&.response_json
  end

  def self.initial_record(captured_term)
    captured_term.ai_responses.min_by(&:created_at)
  end

  private_class_method :from_target, :from_native, :sentence_card, :pick_example, :initial_response, :initial_record
end
