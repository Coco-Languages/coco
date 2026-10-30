# Las pistas de una carta al estudiar (escalera v6, coco-hq/docs/cartas-temas-abiertos.md › 1).
# Primero las de significado, después oraciones con la palabra tapada; una por toque:
#
#   Definición: significado completo → la palabra en tu idioma → oraciones tapadas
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
  QUALITIES = %w[wrong hard good easy].freeze
  # pronombres pegados al verbo en español: llévatelo, dármelo, diciéndole
  CLITICS = /(?:me|te|se|nos|os|lo|la|los|las|le|les)+\z/

  def self.for(card)
    new(card).hints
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
    @data = @term&.ai_responses&.select { |response| response.question.nil? }&.min_by(&:created_at)&.response_json
  end

  # [{ "kind" => "short" | "meaning" | "translation" | "sentence", "text" => ... }]
  def hints
    return [] unless @data.is_a?(Hash) && @data["detected_case"] == "target_language"

    steps = case @card.card_type
            when "definition" then [ meaning, translation ]
            when "term_translation" then [ short, meaning ]
            when "phrase_translation" then [ translation, short ]
            else []
            end
    steps.compact.reject { |hint| hint["text"].blank? || same?(hint["text"], @card.front) } + sentences
  end

  private

  def short
    { "kind" => "short", "text" => blank_definition(@data.dig("short_gloss", "disambiguator")) }
  end

  def meaning
    { "kind" => "meaning", "text" => blank_definition(@data.dig("meaning", "target_language_version", "primary_meaning")) }
  end

  def translation
    { "kind" => "translation", "text" => @data.dig("short_gloss", "translation") }
  end

  # Ejemplos de la IA (de la respuesta y de la acepción) y oraciones reales de OTROS usuarios de
  # páginas públicas, todos de esta acepción. Una oración donde no se encuentra la palabra se salta
  # (nunca se muestra sin tapar).
  def sentences
    excluded = [ @term.context, @card.front, (@card.back if @card.type_phrase_translation?) ].compact_blank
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

  # La definición tapa el lema y solo las formas que no son también otra palabra ("para" de parar
  # y preposición): tapar esas daría un hueco engañoso. Si no aparece, va tal cual.
  def blank_definition(text)
    return text if text.blank?

    blank(text, definition_forms, clitics: false) || text
  end

  # La oración es de esta acepción: se tapan todas las formas. nil si no se encontró ninguna.
  def blank_sentence(text)
    blank(text, forms, clitics: spanish?)
  end

  def blank(text, forms, clitics:)
    found = false
    out = if locution?
            phrases.reduce(text) do |result, (head, rest)|
              result.gsub(phrase_regex(head, rest)) do
                found = true
                match = Regexp.last_match
                "#{match[:head].gsub(/\p{L}+/, BLANK)}#{match[:gap]}#{match[:rest].gsub(/\p{L}+/, BLANK)}"
              end
            end
          else
            text.gsub(/\p{L}+/) do |word|
              hit = forms.include?(word.downcase) || (clitics && forms.include?(without_clitics(word.downcase)))
              found ||= hit
              hit ? BLANK : word
            end
          end
    found ? out : nil
  end

  # "llévatelo" → "lleva": sin los pronombres y sin el acento que se le puso al pegarlos
  def without_clitics(word)
    base = word.sub(CLITICS, "")
    return nil if base == word || base.length < 2

    base.unicode_normalize(:nfd).delete("́").unicode_normalize(:nfc)
  end

  # Palabra entera, mayúsculas da igual, acentos no (esta/está son palabras distintas).
  # La locución puede venir partida por hasta dos palabras ("me dio mucha risa"); esas no se tapan.
  def phrase_regex(head, rest)
    words = ->(text) { text.split.map { |word| Regexp.escape(word) }.join('\s+') }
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
    lemma&.key || Lemma.key_for(lemma_text)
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
      ([ *verb_keys(lemma_key), @term.term, @term.form ] + known).compact_blank.map { |form| Lemma.key_for(form) }.uniq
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

  def key(text)
    text.to_s.squish.downcase
  end

  def same?(text, other)
    key(text) == key(other)
  end
end
