# El modelo a veces escapa dos veces dentro del JSON estructurado: escribe \\u00f3 en vez de "ó"
# (JSON.parse deja el texto literal "ó"), o \\" en vez de \" para unas comillas, y entonces el
# string se cierra ahí y lo que seguía se pierde (queda una barra al final). Visto en "give away",
# 2026-10-31: "opci\u00f3n m\u00e1s", y la nota de "soltar" cortada en "de golpe: \".
# repair arregla lo que se puede (escapes, comillas) y marca el corte con "…".
#
# También a veces rompe los acentos, casi siempre al traducir al español: "mÃĄquina" por "máquina", "ÂżPuedo" por
# "¿Puedo" (15 de 183 respuestas en prod, 2026-12-25). Son los dos bytes UTF-8 de la letra leídos cada uno en un
# alfabeto de un byte, y mezcla varios alfabetos en la misma respuesta, así que no hay una conversión única: se
# mira par por par. Un par puede salir de varias letras ("ÃŠ" es é, ê o Ê según el alfabeto), y cambiarlo por la
# equivocada es peor que dejarlo roto: solo se arregla si, con los idiomas de la respuesta, queda una sola letra
# posible. Lo demás se queda como está y garbled? lo sigue marcando.
#
# 2026-12-27 apareció otro alfabeto, el báltico (ISO-8859-13 / Windows-1257), donde el byte C3 se lee Ć y C2 se lee Ā:
# "mĆ”s", "TambiĆ©n", "pĆ©sima" en «atroz». Ahí la á sale con unas comillas (”), así que ese par solo cuenta pegado
# a una letra ("mĆ”s", "estĆ”"); «“Ć”» entre comillas es texto sano. En ISO-8859-16 la Ć es el byte C5 (la œ francesa),
# así que el primer byte de la letra se saca del mismo alfabeto que el segundo.
module AiText
  ESCAPE_RUN = /(?:\\u\h{4})+/
  ESCAPES = /\\u\h{4}|\\["n]|\\\z/

  # Segundo carácter de un par. Sin comillas, guiones, espacio duro ni punto medio: «Ã» y “Â” son texto sano que
  # habla de una letra. ‰ es el único signo visto ("Ă‰l")
  SECOND = '\u0080-\u009F\u00A1-\u00AA\u00AC-\u00B6\u00B8-\u00BA\u00BC-\u00BF\u0100-\u024F‰'
  # "Ăștia" al empezar una palabra es rumano sano
  # en el báltico el segundo byte también puede ser Æ Ø æ ø ("ĀæPuedo"), o un signo: la á y la ¡ con ” ("mĆ”s"), y en
  # Windows-1257 la Ñ con ‘ ("AĆ‘O"), la Ó con “, la Ä con „, etc. El signo solo cuenta pegado a una letra: seguido de
  # una ("mĆ”s", "AĆ‘O") o detrás de una minúscula ("estĆ”"); «“Ć”» y "IVIĆ”" son texto sano
  BALTIC_SECOND = "#{SECOND}ÆØæø"
  BALTIC_SIGNS = "€‚„…‹‘’“”•–™›"
  BROKEN_PAIR = /(?<![[:alpha:]])Ă(?![şș])[#{SECOND}]|(?<=[[:alpha:]])Ă[#{SECOND}]|[ÃÂ][#{SECOND}]|
                 [ĆĀ][#{BALTIC_SECOND}]|[ĆĀ][#{BALTIC_SIGNS}](?=[[:alpha:]])|(?<=[[:lower:]])[ĆĀ][#{BALTIC_SIGNS}]/x
  # el segundo byte se perdió por invisible: "DeberÃas". Solo dentro de una palabra en minúsculas ("NÃO" es sano)
  LOST_BYTE = /(?<=[a-z])Ã(?=[a-z])/
  # de la letra quedó otra cosa: se marcan todas, y se arreglan solo las palabras vistas (KNOWN_WORDS)
  # "comķn" (común, en «atroz», 2026-12-27): una ķ dentro de una palabra en minúsculas no es de ningún idioma ofrecido
  LOST_LETTER = /(?<=[a-z])º(?=[a-z]{2})|\bÃL\b|(?<=[a-z])ķ(?=[a-z])/
  GARBLED = Regexp.union(ESCAPES, BROKEN_PAIR, LOST_BYTE, LOST_LETTER)
  KNOWN_WORDS = { /(?<=\b[bB])Ão(?=squeda)/ => "ú", /(?<=\b[nN])º(?=mero)/ => "ú", /(?<=\b[cC]om)ķ(?=n)/ => "ú" }.freeze

  # los alfabetos vistos donde el byte C3 se lee Ã, y donde se lee Ă. ISO-8859-16 está en los dos porque en prod
  # salió mezclado ("Ãștil")
  ALPHABETS = { "Ã" => %w[ISO-8859-1 ISO-8859-4 ISO-8859-10 ISO-8859-16 Windows-1252],
                "Ă" => %w[ISO-8859-2 ISO-8859-16 Windows-1250],
                "Â" => %w[ISO-8859-1 ISO-8859-2 ISO-8859-4 ISO-8859-10 ISO-8859-16 Windows-1250 Windows-1252],
                "Ć" => %w[ISO-8859-13 Windows-1257 ISO-8859-16],
                "Ā" => %w[ISO-8859-13 Windows-1257] }.freeze
  # por código de Language::OFFERED; un idioma que no esté aquí deja sus respuestas sin arreglar
  LETTERS = { "es" => "áéíóúüñÁÉÍÓÚÜÑ¿¡ºª", "en" => "", "fr" => "àâæçéèêëîïôœùûüÿÀÂÆÇÉÈÊËÎÏÔŒÙÛÜŸ",
              "pt" => "áâãàçéêíóôõúÁÂÃÀÇÉÊÍÓÔÕÚºª", "it" => "àèéìíîòóùúÀÈÉÌÍÎÒÓÙÚ", "de" => "äöüßÄÖÜ" }.freeze

  # languages: los nombres de los idiomas de la respuesta (Language#name). Sin ellos, o con uno que no está en
  # LETTERS, los acentos no se tocan
  def self.repair(value, languages: [])
    case value
    when String then repair_string(value, letters_for(languages))
    when Array then value.map { |item| repair(item, languages: languages) }
    when Hash then value.transform_values { |item| repair(item, languages: languages) }
    else value
    end
  end

  # Letras que no son de ningún idioma ofrecido (ni ASCII): "Ć", "ķ", "Ă" en una respuesta en español. Atrapa una
  # forma nueva de romper acentos que garbled? todavía no conoce (así llegó "mĆ”s", 2026-12-27): SearchTrace la marca
  # y la revisión diaria la muestra. Sin la selección de la página (analyzed_unit), ni respuestas de otro idioma
  # (detected_case other_language), que traen letras propias. Puede marcar un nombre como "Dvořák": se revisa a mano
  FOREIGN_LETTER = /(?![a-zA-Z#{LETTERS.values.join}])\p{L}/
  def self.foreign_letters(value, skip: %w[analyzed_unit])
    case value
    when String then value.scan(FOREIGN_LETTER).uniq
    when Array then value.flat_map { |item| foreign_letters(item, skip: skip) }.uniq
    when Hash
      return [] if value["detected_case"] == "other_language"

      value.flat_map { |key, item| skip.include?(key.to_s) ? [] : foreign_letters(item, skip: skip) }.uniq
    else []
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

  def self.letters_for(languages)
    sets = languages.map { |name| LETTERS[Language::OFFERED.key(name)] }
    sets.include?(nil) ? "" : sets.join
  end

  def self.repair_string(text, letters)
    return text unless text.match?(GARBLED)

    text = text.gsub(ESCAPE_RUN) { |run| decode(run) }
               .gsub('\\"', '"')
               .gsub('\\n', "\n")
               .sub(/\s*\\\z/) { "…" }
    letters.empty? ? text : repair_accents(text, letters)
  end

  def self.repair_accents(text, letters)
    KNOWN_WORDS.each { |word, letter| text = text.gsub(word, letter) } if letters.include?("ú")
    text.gsub(BROKEN_PAIR) { |pair| only_letter(candidates(pair), letters, $~) || pair }
        # el byte invisible es el de la í (guion opcional) o el de la à (espacio duro). Con una o detrás no se
        # sabe: "rÃo" es río, pero "bÃosqueda" era búsqueda
        .gsub(/#{LOST_BYTE}(?!o)/) { |lead| only_letter(%w[í à], letters, $~) || lead }
  end

  # Las letras cuyo segundo byte se lee como pair[1] en algún alfabeto. El primero es fijo, porque a veces mezcla
  # alfabetos dentro del mismo par ("Ãștil"), salvo la Ć, que es C3 en el báltico y C5 en ISO-8859-16
  LEAD = { "Ã" => 0xC3, "Ă" => 0xC3, "Â" => 0xC2, "Ā" => 0xC2 }.freeze
  def self.candidates(pair)
    ALPHABETS.fetch(pair[0]).filter_map do |alphabet|
      lead = LEAD[pair[0]] || pair[0].encode(alphabet).ord
      byte = pair[1].encode(alphabet).ord
      [ lead, byte ].pack("C2").force_encoding("UTF-8") if byte.between?(0x80, 0xBF)
    rescue Encoding::UndefinedConversionError
      nil
    end.uniq
  end

  # La única posible en estos idiomas, o nil. Entre mayúscula y minúscula ("ÃšLTIMO") deciden las letras de al lado;
  # al empezar una palabra en minúsculas ("Ãšnico") no se sabe: Único o único
  def self.only_letter(found, letters, match)
    found = found.select { |letter| letters.include?(letter) }
    if found.size > 1
      before, after = match.pre_match[-1].to_s, match.post_match[0].to_s
      if before.match?(/[[:lower:]]/) then found = found.reject { |letter| letter.match?(/[[:upper:]]/) }
      elsif after.match?(/[[:upper:]]/) then found = found.reject { |letter| letter.match?(/[[:lower:]]/) }
      end
    end
    found.first if found.size == 1
  end

  # una tanda seguida, para que los pares sustitutos (emojis) se junten
  def self.decode(run)
    JSON.parse(%("#{run}"))
  rescue JSON::ParserError
    run
  end
end
