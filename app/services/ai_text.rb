# El modelo a veces escapa dos veces dentro del JSON estructurado: escribe \\u00f3 en vez de "ó"
# (JSON.parse deja el texto literal "ó"), o \\" en vez de \" para unas comillas, y entonces el
# string se cierra ahí y lo que seguía se pierde (queda una barra al final). Visto en "give away",
# 2026-10-31: "opci\u00f3n m\u00e1s", y la nota de "soltar" cortada en "de golpe: \".
# repair arregla lo que se puede (escapes, comillas) y marca el corte con "…".
#
# También a veces escribe los acentos rotos, casi siempre en español cuando la palabra es inglesa: "mÃĄquina"
# por "máquina", "ÂżPuedo" por "¿Puedo" (15 de 183 respuestas en prod, 2026-12-25). Son los dos bytes UTF-8 de la
# letra leídos cada uno en un alfabeto de un byte, y mezcla varios alfabetos en la misma respuesta, así que
# no hay una conversión única: se busca la letra par por par.
module AiText
  ESCAPE_RUN = /(?:\\u\h{4})+/
  ESCAPES = /\\u\h{4}|\\["n]|\\\z/
  # Ã o Ă (byte C3) y Â (C2) seguidas del segundo byte, o de lo que quedó de él. "NÃO" (portugués) no entra
  BROKEN_PAIR = /[ÃĂÂ][\u0080-\u024F\u02C6-\u02DD\u2013-\u2122]|Ã(?=[a-z])|ÃL\b/
  # "nºmero": de la ú solo quedó el segundo byte. "nº" y "n.º" no entran
  BROKEN_U = /(?<=[a-z])º(?=[a-z]{2})/
  GARBLED = Regexp.union(ESCAPES, BROKEN_PAIR, BROKEN_U)
  ALPHABETS = %w[ISO-8859-1 ISO-8859-2 ISO-8859-4 ISO-8859-10 ISO-8859-16 Windows-1250 Windows-1252].freeze
  EXPECTED = "áéíóúüñÁÉÍÓÚÜÑ¿¡«»".chars.freeze

  def self.repair(value)
    case value
    when String then repair_string(value)
    when Array then value.map { |item| repair(item) }
    when Hash then value.transform_values { |item| repair(item) }
    else value
    end
  end

  def self.garbled?(value)
    case value
    when String then value.match?(GARBLED)
    when Array then value.any? { |item| garbled?(item) }
    when Hash then value.values.any? { |item| garbled?(item) }
    else false
    end
  end

  def self.repair_string(text)
    return text unless text.match?(GARBLED)

    text = text.gsub(ESCAPE_RUN) { |run| decode(run) }
               .gsub('\\"', '"')
               .gsub('\\n', "\n")
               .sub(/\s*\\\z/) { "…" }
    repair_accents(text)
  end

  def self.repair_accents(text)
    text.gsub(/(?<!per)Ão(?=[b-df-hj-np-tv-z][a-z])/, "ú") # "bÃosqueda": el º de la ú quedó como o
        .gsub(BROKEN_PAIR) do |pair|
          case pair
          when "Ã" then "í" # "DeberÃas": el segundo byte de la í es un guion invisible, y se perdió
          when "ÃL" then "Él"
          else letter_for(pair) || pair
          end
        end
        .gsub(BROKEN_U, "ú")
  end

  # La letra cuyo segundo byte se lee como pair[1] en algún alfabeto. Un signo puede salir de varios:
  # gana la que se usa en español, y si no, la primera (à, ç, ê…)
  def self.letter_for(pair)
    lead = pair[0] == "Â" ? 0xC2 : 0xC3
    # Ă solo es C3 en los alfabetos de Europa central
    alphabets = pair[0] == "Ă" ? %w[ISO-8859-2 Windows-1250] + ALPHABETS : ALPHABETS
    letters = alphabets.filter_map do |alphabet|
      byte = pair[1].encode(alphabet).ord
      [ lead, byte ].pack("C2").force_encoding("UTF-8") if byte.between?(0x80, 0xBF)
    rescue Encoding::UndefinedConversionError
      nil
    end
    letters.find { |letter| EXPECTED.include?(letter) } || letters.first
  end

  # una tanda seguida, para que los pares sustitutos (emojis) se junten
  def self.decode(run)
    JSON.parse(%("#{run}"))
  rescue JSON::ParserError
    run
  end
end
