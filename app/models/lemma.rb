# La palabra base o la locución canónica de un idioma: "correr", "ir", "echar de menos". Las
# acepciones cuelgan del lema y las formas ("corriste", "fui") llegan a él por `inflections`.
# Formas y acepciones solo se relacionan a través del lema. Diseño:
# coco-hq/docs/diccionario-por-acepciones.md › "ligar las formas a su palabra base".
class Lemma < ApplicationRecord
  belongs_to :language
  has_many :inflections, dependent: :delete_all
  has_many :senses, dependent: :restrict_with_exception

  def self.key_for(text)
    CaptureSearch.normalized_term(text).downcase
  end

  def self.for!(language, text)
    text = CaptureSearch.normalized_term(text)
    create_or_find_by!(language: language, key: text.downcase) { |lemma| lemma.text = text }
  end

  # Los lemas posibles de lo que se buscó: los de la lista de formas ("fui" → ir, ser), más la
  # forma misma como lema ("como" → comer y como; "vino" → venir y vino), más el verbo pronominal
  # ("acuerdo" → acordar → acordarse; "voy" → ir → irse), más las locuciones que
  # contienen alguno como palabra completa ("echo" → echar → "echar de menos"), pero solo si sus
  # otras palabras también están en la oración: "de" en "la casa de mi madre" no trae "echar de
  # menos", y en "te echo de menos" sí. Si se escapa una, la llamada completa dice el lema y el
  # selector tardío la encuentra igual (DictionaryLookup#settle_sense).
  #
  # each_word: si se seleccionaron varias palabras, también cada una ("jotted down" no es una forma
  # de la lista, pero "jotted" sí, y de "jot" sale "jot down"). Las mismas consultas, con todas las
  # palabras a la vez. Solo para ofrecer acepciones al selector (Sense.candidates_for, que las ordena):
  # sin él, lo devuelto son los lemas de la selección entera, que es lo que necesita quien recicla una
  # respuesta por lema (DictionaryLookup#recycle_lemma).
  def self.possible_for(word, language:, context: nil, each_word: false)
    key = key_for(word)
    return none if key.blank?

    forms = [ key, *(selected_words(word) if each_word) ].uniq
    direct = where(language: language).where(id: Inflection.where(language: language, form: forms).select(:lemma_id))
                                      .or(where(language: language, key: forms))
    # "quédate", "pásame", "dámelo": la lista de formas no trae el verbo con pronombres pegados
    stems = unknown_forms(forms, language).flat_map { |form| without_clitics(form, language) }
    direct = direct.or(where(language: language, id: Inflection.where(language: language, form: stems).select(:lemma_id)))
                   .or(where(language: language, key: stems)) if stems.any?
    # la lista de formas no tiene verbos pronominales ("me acuerdo" → acordar, no acordarse), y la
    # IA sí los da como lema: se busca también el verbo con "se"
    pronominal = (forms + direct.pluck(:key)).grep(/[aeií]r\z/).map { |verb| "#{verb}se" }
    direct = direct.or(where(language: language, key: pronominal)) if pronominal.any?
    # con el pronominal, aunque no sea lema propio: "diste" → dar → "darse cuenta"
    words = (forms + direct.pluck(:key) + pronominal).uniq
    # cada signo se escapa (en las regex de Postgres, \ + no alfanumérico = literal)
    alternatives = words.map { |w| w.gsub(/[^\p{L}\p{N}\s]/) { |char| "\\#{char}" } }.join("|")
    locutions = where(language: language).where("lemmas.key LIKE '% %'")
                                         .where("lemmas.key ~ ?", "(^|[^[:alnum:]_])(#{alternatives})([^[:alnum:]_]|$)")
    present = words_in("#{word} #{context}", language)
    # el "se" suelto de un pronominal en francés ("se souvenir" con "je me souviens") no cuenta
    fitting = locutions.pluck(:id, :key).select { |_, k| (words_of(k) - %w[se s]).all? { |w| present.include?(fold(w)) } }
    direct.or(where(id: fitting.map(&:first)))
  end

  # Más palabras que esto ya no es "una palabra con algo pegado", sino un trozo de oración: mirar cada
  # una ofrecería acepciones de medio diccionario.
  MAX_SELECTED_WORDS = 5

  # Las palabras de una selección de varias ("I regret" → i, regret); [] si es una sola o demasiadas.
  def self.selected_words(text)
    words = key_for(text).tr("’", "'").split.map { |word| key_for(word) }.reject(&:blank?).uniq
    words.size.between?(2, MAX_SELECTED_WORDS) ? words : []
  end

  # De estas formas, las que no están en la lista ni son un lema.
  def self.unknown_forms(forms, language)
    return [] unless CLITICS.key?(language.code)

    forms - Inflection.where(language: language, form: forms).distinct.pluck(:form) - where(language: language, key: forms).pluck(:key)
  end

  # Pronombres que se pegan al verbo, por idioma (los que no los pegan no van: inglés, francés). Un
  # idioma nuevo que los pega se agrega aquí y en stem_variants; ver docs/adding-a-language.md › "Adding a target
  # language".
  CLITICS = { "es" => /\A(?:me|te|se|nos|os|le|les|lo|los|la|las)+\z/,
              "it" => /\A(?:mi|ti|si|ci|vi|lo|la|li|le|ne|gli|me|te|se|ce|ve|glie)+\z/ }.freeze

  # Las raíces posibles de un verbo con pronombres pegados ("quédate" → queda; "dammelo" → da).
  # Solo con el idioma meta de la búsqueda. Si una raíz no es forma de nada, no trae candidatos.
  def self.without_clitics(key, language)
    clitics = CLITICS[language.code] or return []

    splits = (2...key.length).filter_map { |i| [ key[0...i], key[i..] ] if key[i..].match?(clitics) }
    splits.flat_map { |stem, rest| stem_variants(stem, rest, language.code) }.compact.uniq
  end

  # Lo que el pronombre le cambia al verbo, por idioma
  def self.stem_variants(stem, rest, code)
    case code
    # el acento que agrega el pronombre: "quéda" → queda, "dá" → da; y la letra que se cae antes
    # de "nos" y "os": "vámo|nos" → vamos, "senta|os" → sentad
    when "es"
      plain = stem.tr("áéíóú", "aeiou")
      dropped = ("#{plain}s" if rest.start_with?("nos")) || ("#{plain}d" if rest.start_with?("os"))
      [ stem, plain, dropped ]
    # la consonante doblada tras un monosílabo ("dam|melo" → da, "dim|mi" → di) y el infinitivo
    # sin su -e ("dir|telo" → dire)
    when "it" then [ stem, (stem.chop if stem[-1] == rest[0]), ("#{stem}e" if stem.end_with?("r")) ]
    else [ stem ]
    end
  end

  # Abreviaturas de chat: valen como la palabra entera al buscar locuciones ("q onda", "echo d menos")
  CHAT_SPELLINGS = { "es" => { "q" => "que", "k" => "que", "ke" => "que", "d" => "de", "x" => "por", "xq" => "porque",
                               "pq" => "porque", "tb" => "también", "tmb" => "también" } }.freeze

  def self.words_of(text)
    text.to_s.downcase.scan(/[\p{L}\p{N}]+/)
  end

  # Las palabras del texto y sus lemas, sin acentos: "te echo de menos" → te, echo, echar, de,
  # menos... Sin acentos porque en chats y letras se escribe "que onda" por "qué onda"; con las
  # abreviaturas de chat desplegadas ("q" → que).
  def self.words_in(text, language)
    tokens = words_of(text).uniq
    tokens |= tokens.filter_map { |token| CHAT_SPELLINGS.fetch(language.code, {})[token] }
    # y sin pronombres pegados, aunque sea forma conocida: "date cuenta" y "dándome cuenta" traen
    # dar (para "darse cuenta"). Aquí solo hace el filtro más permisivo, nunca agrega candidatos.
    stems = tokens.flat_map { |token| without_clitics(token, language) }
    keys = where(id: Inflection.where(language: language, form: tokens + stems).select(:lemma_id)).pluck(:key)
    (tokens + keys).map { |w| fold(w) }.to_set
  end

  # Para comparar palabras de una locución con las de la oración: sin acentos, y un verbo sin sus
  # pronombres pegados ("tomarle el pelo" vale con "me tomó el pelo", "darse cuenta" con "me di
  # cuenta", "pasársela" con "la pasé"). Los pronombres son del español; en otro idioma casi nunca
  # cambian nada y, si cambian, solo hacen el filtro más permisivo.
  def self.fold(word)
    plain = word.unicode_normalize(:nfd).gsub(/\p{Mn}/, "")
    verb = plain.sub(/(?:se|me|te|nos|os|le|les|lo|los|la|las)+\z/, "")
    verb.match?(/[aei]r\z/) ? verb : plain
  end

  def locution?
    key.include?(" ")
  end
end
