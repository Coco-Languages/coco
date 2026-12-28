# Las pistas de una carta al estudiar (coco-hq/docs/pistas.md).
# Primero las de significado, después oraciones con la palabra tapada; una por toque:
#
#   Definición: la palabra en tu idioma → oraciones tapadas (el frente ya es el significado completo)
#   Traducción: seña corta → significado completo → oraciones tapadas
#   Frase:      la palabra en tu idioma → su seña corta → oraciones tapadas (sin la del dorso)
#
# Nunca la palabra, nunca tu propia oración (la ves en el dorso), nunca lo que ya está en el frente.
# Cero IA: todo sale de la respuesta con la que se hizo la carta y de su acepción.
#
# Calificar con pista (si necesitaste pista, no fue fácil): con cualquier pista se va "Acerté
# fácil"; con una oración (te sopla la palabra) quedan solo "Lo olvidé" y "Apenas acerté".
# Cuántas viste se guarda en flashcard_repetitions.hints_used.
class CardHints
  MAX_SENTENCES = 6
  BLANK = "___".freeze
  # Una palabra con apóstrofo o guion por dentro cuenta entera: aujourd'hui, peut-être, don't
  TOKEN = /\p{L}+(?:['’-]\p{L}+)*/
  QUALITIES = %w[wrong hard good easy].freeze

  def self.for(card)
    new(card).hints
  end

  # El frente de una carta Definición: el significado completo con la palabra tapada; si la respuesta no lo
  # trae, la seña corta. nil si no hay ninguno.
  def self.definition_front(card)
    hints = new(card)
    hints.blank_definition(hints.full_meaning.presence || hints.sign).presence
  end

  # Las notas que quedan después de ver pistas de estos tipos.
  def self.qualities_for(kinds)
    if kinds.include?("sentence") then %w[wrong hard]
    elsif kinds.any? then %w[wrong hard good]
    else QUALITIES
    end
  end

  # La nota que de verdad se guarda: si pediste una que la pista quitó, la mejor que quedaba.
  # Devuelve [nota, pistas usadas].
  def self.grade(card, quality, hints_used)
    hints = self.for(card)
    used = hints_used.to_i.clamp(0, hints.size)
    allowed = qualities_for(hints.first(used).map { |hint| hint["kind"] })
    [ allowed.include?(quality.to_s) ? quality.to_s : allowed.last, used ]
  end

  def initialize(card)
    @card = card
    @term = card.captured_term
    @data = card.answer
  end

  # [{ "kind" => "short" | "meaning" | "translation" | "sentence", "text" => ... }]
  def hints
    return custom_hints if @card.type_custom?
    # sin su búsqueda, una carta de "¿cómo digo?" todavía trae su propia nota (extra)
    return native_hints if @card.extra.to_h["option"].present? || DictionaryAnswer.new(@data).native?
    return [] unless DictionaryAnswer.new(@data).target?

    steps = case @card.card_type
            when "definition" then [ (meaning if same?(sign, @card.front)), translation ] # frente viejo, con la seña: el significado aún ayuda
            when "term_translation" then [ short, meaning ]
            when "phrase_translation" then [ translation, short ]
            else []
            end
    steps.compact.reject { |hint| hint["text"].blank? || same?(hint["text"], @card.front) } + sentences
  end

  # La seña corta y el significado completo, sin tapar
  def sign = @data.to_h.dig("short_gloss", "disambiguator")
  def full_meaning = @data.to_h.dig("meaning", "target_language_version", "primary_meaning")

  # La definición tapa el lema y solo las formas que no son también otra palabra ("para" de parar
  # y preposición): tapar esas daría un hueco engañoso. Si no aparece, va tal cual.
  def blank_definition(text)
    return text if text.blank?

    blank(text, definition_forms, clitics: false) || text
  end

  private

  # Carta propia: solo la pista que escribiste (cuenta como pista de significado: quita "Acerté fácil").
  def custom_hints
    text = @card.extra.to_h["hint"].presence
    text ? [ { "kind" => "own", "text" => text } ] : []
  end

  # "¿Cómo digo?" (Michael, 2026-11-09): la nota de uso de la opción en tu idioma (antes iba siempre
  # a la vista bajo el frente) y su traducción corta, que dice cuál de las opciones es si agregaste
  # varias con la misma oración o con el mismo término de frente ("Solo la frase", desde 2026-11-30;
  # en las cartas viejas el frente ya es esa traducción y se salta). Si la nota nombra la opción, se tapa. Sin oraciones: el dorso ya es
  # tu oración.
  def native_hints
    option = DictionaryAnswer.new(@data).option(@card.extra.to_h["option"], @card.back)
    note = option&.dig("usage_note_native_lang").presence || @card.extra.to_h["hint"]
    steps = [ { "kind" => "usage", "text" => note } ]
    steps << { "kind" => "translation", "text" => option["native_translation"] } if option
    phrase = option&.dig("target_phrase") || @card.extra.to_h["option"]
    steps.reject { |hint| hint["text"].blank? || same?(hint["text"], @card.front) }
         .map { |hint| hint.merge("text" => blank_phrase(hint["text"], phrase)) }
  end

  def blank_phrase(text, phrase)
    return text if phrase.blank?

    text.unicode_normalize(:nfc).gsub(/(?<!\p{L})#{Regexp.escape(phrase.unicode_normalize(:nfc))}(?!\p{L})/i) do |match|
      match.gsub(/\p{L}+/, BLANK)
    end
  end

 # En una oración entera (lemma null) el disambiguator es una nota de la IA, no una seña.
  def short
    return if DictionaryAnswer.new(@data).sentence?

    { "kind" => "short", "text" => blank_definition(sign) }
  end

  def meaning
    { "kind" => "meaning", "text" => blank_definition(full_meaning) }
  end

  def translation
    { "kind" => "translation", "text" => @data.dig("short_gloss", "translation") }
  end

  # Ejemplos de la IA (de la respuesta y de la acepción) y oraciones reales de OTROS usuarios de
  # páginas públicas, todos de esta acepción. Una oración donde no se encuentra la palabra se salta
  # (nunca se muestra sin tapar).
  def sentences
    excluded = [ @card.context, @term.context, @card.front, (@card.back if @card.type_phrase_translation?) ].compact_blank
    (ai_sentences + real_sentences).compact_blank.uniq { |sentence| key(sentence) }
                                   .reject { |sentence| excluded.any? { |other| same?(sentence, other) } }
                                   .filter_map { |sentence| blank_sentence(sentence) }
                                   .first(MAX_SENTENCES)
                                   .map { |text| { "kind" => "sentence", "text" => text } }
  end

  def ai_sentences
    [ @data, @term.sense&.data ].flat_map do |data|
      Array(data.to_h.dig("meaning", "target_language_version", "example_sentences")).map { |example| example["sentence"] }
    end
  end

  def real_sentences
    return [] if @term.sense.nil?

    @term.sense.sense_examples.where.not(user_id: @card.user_id).where.not(context_url: nil).where.not(sentence: nil)
         .order(:created_at).limit(20).pluck(:sentence)
  end

  # La oración es de esta acepción: se tapan todas las formas, también con pronombres pegados
  # ("llévatelo", Lemma.without_clitics). nil si no se encontró ninguna.
  def blank_sentence(text)
    blank(text, forms, clitics: true)
  end

  # Tapa con "___" cada palabra de `text` que sea la palabra de la carta. Devuelve el texto tapado,
  # o nil si no tapó nada (quien llama decide: la oración se salta, la definición va tal cual).
  #   forms:   las formas que cuentan (`forms` en oraciones, `definition_forms` en definiciones)
  #   clitics: probar también sin pronombres pegados ("llévatelo" → lleva); solo en oraciones
  def blank(text, forms, clitics:)
    # una oración pegada de la web puede venir en NFD (la tilde aparte), donde \p{L}+ se corta
    text = text.unicode_normalize(:nfc)
    found = false
    out = if locution?
            # Locución: se busca la frase entera ("me di cuenta", "me dio mucha risa"), un par
            # [primera palabra, resto] a la vez, de la más larga a la más corta. Se tapan la
            # primera palabra y el resto, palabra por palabra ("___ ___"); las que quedan en medio
            # (gap: "mucha") y lo que hay alrededor no se tocan, así "de" o "qué" sueltos nunca se tapan.
            phrases.reduce(text) do |result, (head, rest)|
              result.gsub(phrase_regex(head, rest)) do
                found = true
                match = Regexp.last_match
                "#{match[:head].gsub(/\p{L}+/, BLANK)}#{match[:gap]}#{match[:rest].gsub(/\p{L}+/, BLANK)}"
              end
            end
          else
            # Palabra suelta: se recorre el texto palabra por palabra (\p{L}+ = letras de cualquier
            # alfabeto, con acentos; la puntuación y los espacios quedan igual). Una palabra se tapa
            # si, en minúsculas, es una de las formas ("Lleva" → lleva), o si quitándole los
            # pronombres pegados queda una (Lemma.without_clitics da las raíces posibles, también
            # sin el acento que agregó el pronombre: "llévatelo" → lléva, lleva). Los acentos
            # cuentan: "está" no tapa "esta".
            # Una palabra que ya es forma de algo ("vale", "vela") nunca se parte en verbo +
            # pronombre (va+le, ve+la), como en Lemma.possible_for.
            # Primero la palabra entera con su apóstrofo o guion (TOKEN: "aujourd'hui" se tapa
            # entera); si no es forma, cada parte por separado ("l'eau" tapa "eau").
            known = clitics ? known_words(text) : Set.new
            text.gsub(TOKEN) do |token|
              if forms.include?(normalized(token))
                found = true
                next BLANK
              end

              token.gsub(/\p{L}+/) do |word|
                hit = forms.include?(word.downcase) ||
                      (clitics && !known.include?(word.downcase) &&
                       Lemma.without_clitics(word.downcase, @card.language).intersect?(forms))
                found ||= hit
                hit ? BLANK : word
              end
            end
          end
    found ? out : nil
  end

  # Las palabras del texto que ya son forma o lema de algo en este idioma (una consulta por texto).
  def known_words(text)
    words = text.scan(/\p{L}+/).map(&:downcase).uniq
    (Inflection.where(language_id: @card.language_id, form: words).pluck(:form) +
     Lemma.where(language_id: @card.language_id, key: words).pluck(:key)).to_set
  end

  # Palabra entera, mayúsculas da igual, acentos no (esta/está son palabras distintas).
  # La locución puede venir partida por hasta dos palabras ("me dio mucha risa"); esas no se tapan.
  def phrase_regex(head, rest)
    words = ->(text) { text.split.map { |word| Regexp.escape(word).gsub("'", "['’]") }.join('\s+') }
    /(?<!\p{L})(?<head>#{words.(head)})(?<gap>(?:\s+\p{L}+){0,2}?\s+)(?<rest>#{words.(rest)})(?!\p{L})/i
  end

  def lemma_text
    @data["lemma"].presence || @term.term
  end

  def lemma
    return @lemma if defined?(@lemma)

    @lemma = @term.sense&.lemma || Lemma.find_by(language_id: @card.language_id, key: Lemma.key_for(lemma_text))
  end

  def lemma_key
    normalized(lemma&.key || Lemma.key_for(lemma_text))
  end

  def locution?
    lemma_key.include?(" ")
  end

  def spanish?
    @card.language&.code == "es"
  end

  # El lema, lo buscado, la forma vista y todas sus formas conocidas.
  # El lema, lo buscado, la forma vista y todas sus formas conocidas. Un pronominal ("ponerse") toma
  # las del verbo ("pongo", "pone"): la lista de formas no los trae, y el pronombre va suelto.
  def forms
    @forms ||= begin
      known = Inflection.where(lemma_id: own_lemma_ids).pluck(:form)
      ([ *verb_keys(lemma_key), @term.term, @term.form ] + known).compact_blank.map { |form| normalized(Lemma.key_for(form)) }.uniq
    end
  end

  def definition_forms
    @definition_forms ||= begin
      others = Inflection.where(language_id: @card.language_id, form: forms).where.not(lemma_id: own_lemma_ids).pluck(:form) +
               Lemma.where(language_id: @card.language_id, key: forms).where.not(id: own_lemma_ids).pluck(:key)
      verb_keys(lemma_key) + (forms - others)
    end
  end

  def own_lemma_ids
    @own_lemma_ids ||= ([ lemma&.id ] + Lemma.where(language_id: @card.language_id, key: verb_keys(lemma_key)).pluck(:id)).compact.uniq
  end

  # "ponerse" → ponerse, poner (solo en español); lo demás, tal cual
  def verb_keys(word)
    spanish? && word.end_with?("rse") ? [ word, word.delete_suffix("se") ] : [ word ]
  end

  # Una locución se tapa entera, nunca sus palabras sueltas ("de", "qué"): sus formas conocidas
  # ("echo de menos") y su primera palabra en cualquier forma seguida del resto ("di cuenta" para
  # "darse cuenta"). Pares [primera palabra, resto], la más larga primero.
  def phrases
    @phrases ||= begin
      head, *rest = lemma_key.split
      heads = verb_keys(head)
      head_forms = heads + Inflection.joins(:lemma).where(lemmas: { language_id: @card.language_id, key: heads }).pluck(:form)
      (forms.select { |form| form.include?(" ") } + head_forms.map { |form| ([ form ] + rest).join(" ") })
        .uniq.sort_by { |phrase| -phrase.length }.map { |phrase| phrase.split(" ", 2) }
    end
  end

  # minúsculas y el apóstrofo recto (’ → '), para comparar palabras
  def normalized(word)
    word.to_s.unicode_normalize(:nfc).downcase.tr("’", "'")
  end

  def key(text)
    text.to_s.squish.downcase
  end

  def same?(text, other)
    key(text) == key(other)
  end
end
