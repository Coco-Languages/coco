# El modelo a veces escapa dos veces dentro del JSON estructurado: escribe \\u00f3 en vez de "ó"
# (JSON.parse deja el texto literal "ó"), o \\" en vez de \" para unas comillas, y entonces el
# string se cierra ahí y lo que seguía se pierde (queda una barra al final). Visto en "give away",
# 2026-10-31: "opci\u00f3n m\u00e1s", y la nota de "soltar" cortada en "de golpe: \".
# repair arregla lo que se puede (escapes, comillas) y marca el corte con "…".
module AiText
  ESCAPE_RUN = /(?:\\u\h{4})+/
  GARBLED = /\\u\h{4}|\\["n]|\\\z/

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

    text.gsub(ESCAPE_RUN) { |run| decode(run) }
        .gsub('\\"', '"')
        .gsub('\\n', "\n")
        .sub(/\s*\\\z/) { "…" }
  end

  # una tanda seguida, para que los pares sustitutos (emojis) se junten
  def self.decode(run)
    JSON.parse(%("#{run}"))
  rescue JSON::ParserError
    run
  end
end
