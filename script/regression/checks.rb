# Lo que se espera de cada caso de cases.yml (lo usan run.rb y compare.rb).

def check(spec, data, word)
  problems = []
  expected_case = spec["case"] || "target_language"
  problems << "caso #{data['detected_case']}" if data["detected_case"] != expected_case
  return problems + check_options(spec, data) if expected_case == "native_language"
  return problems if expected_case != "target_language"

  # una respuesta en idioma meta no trae opciones de "¿cómo digo?" (que no se mezclen los dos casos)
  problems << "trae opciones de «¿cómo digo?»" if Array(data["translation_options"]).any?

  lemma = data["lemma"].to_s.downcase
  problems << "lema #{lemma.inspect}" if spec["lemma"] && spec["lemma"].none? { |l| l.casecmp?(lemma) }
  unit = data["analyzed_unit"].to_s.downcase
  problems << "unidad #{unit.inspect}" if spec["unit"] && !unit.include?(spec["unit"].downcase)
  registers = Array(data["register"]).map(&:to_s)
  problems << "registro #{registers.inspect}" if spec["register"] && (spec["register"] & registers).empty?
  gloss = data.dig("short_gloss", "translation").to_s.downcase
  problems << "gloss #{gloss.inspect}" if spec["gloss"] && spec["gloss"].none? { |g| gloss.include?(g.downcase) }
  definition = data.dig("meaning", "target_language_version", "primary_meaning").to_s
  used = [ data["lemma"], word ].compact.map(&:strip).select { |w| w.length >= 3 }.find do |w|
    definition.match?(/(?<![[:alpha:]])#{Regexp.escape(w)}(?![[:alpha:]])/i)
  end
  problems << "la definición usa #{used.inspect}" if used
  problems
end

# "¿Cómo digo?" (coco#41): las opciones esperadas, las que no encajan, cada una con su banda y tu
# oración en el idioma meta, y nada del caso "¿qué quiere decir?" (que no se mezclen los dos casos).
def check_options(spec, data)
  problems = []
  options = Array(data["translation_options"])
  phrases = options.map { |op| op["target_phrase"].to_s.downcase }
  problems << "sin opciones" if options.empty?
  if spec["options"] && spec["options"].none? { |o| phrases.any? { |p| p.include?(o.downcase) } }
    problems << "opciones #{phrases.inspect}"
  end
  if spec["first"] && spec["first"].none? { |o| phrases.first.to_s.include?(o.downcase) }
    problems << "primera opción #{phrases.first.inspect}"
  end
  problems << "opción sin fit" if options.any? { |op| op["fit"].blank? }
  bad = Array(spec["not_options"]).select { |o| phrases.any? { |p| p.include?(o.downcase) } }
  problems << "no encaja: #{bad.inspect}" if bad.any?
  problems << "opción sin banda" if options.any? { |op| op["frequency_level"].nil? }
  if spec["sentence"].present? && options.any? { |op| op["sentence_in_target"].blank? }
    problems << "opción sin oración en el idioma meta"
  end
  problems << "trae significado (caso «¿qué quiere decir?»)" if data["meaning"].present?
  problems << "trae seña o traducción en la cabeza" if data["short_gloss"].to_h.values.any?(&:present?)
  problems
end
