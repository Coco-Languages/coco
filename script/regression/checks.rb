# Cómo se busca cada caso de cases.yml y lo que se espera de él (lo usan run.rb y compare.rb).

# Los argumentos de AiDictionary.lookup, como los manda la app: siempre con su pestaña (mode_hint)
def lookup_args(spec)
  { word_or_phrase: spec["word"], context_sentence: spec["sentence"],
    target_language: Language::OFFERED.fetch(spec["target"]), native_language: Language::OFFERED.fetch(spec["native"]),
    mode_hint: spec["mode"] || (spec["case"] == "native_language" ? "expression" : "meaning") }
end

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
  form = data["form_translation"].to_s
  problems << "forma vista #{form.inspect}" if spec["form"] && spec["form"].none? { |re| form.match?(Regexp.new(re, Regexp::IGNORECASE)) }
  registers = Array(data["register"]).map(&:to_s)
  problems << "registro #{registers.inspect}" if spec["register"] && (spec["register"] & registers).empty?
  gloss = data.dig("short_gloss", "translation").to_s.downcase
  problems << "gloss #{gloss.inspect}" if spec["gloss"] && spec["gloss"].none? { |g| gloss.include?(g.downcase) }
  problems << "ninguna de sus lecturas: #{gloss.inspect}" if spec["senses"] && senses_in(spec, data).empty?
  problems << "mezcla lecturas en la seña: #{gloss.inspect}" if spec["senses"] && senses_in(spec, data).size > 1
  definition = data.dig("meaning", "target_language_version", "primary_meaning").to_s
  used = [ data["lemma"], word ].compact.map(&:strip).select { |w| w.length >= 3 }.find do |w|
    definition.match?(/(?<![[:alpha:]])#{Regexp.escape(w)}(?![[:alpha:]])/i)
  end
  problems << "la definición usa #{used.inspect}" if used
  problems + check_one_sense(spec, data)
end

# Las lecturas de una oración ambigua (`senses`) que salen en la traducción de la seña
def senses_in(spec, data)
  gloss = data.dig("short_gloss", "translation").to_s
  spec["senses"].select { |_name, re| gloss.match?(Regexp.new(re, Regexp::IGNORECASE)) }.keys
end

# Una sola acepción por entrada: la definición, la seña y los ejemplos (en el idioma meta) hablan de la
# misma idea, la de la oración. Una regex no juzga si la definición es buena: atrapa las mezclas conocidas.
# Lo demás se lee a ciegas en -ciega.md (bin/compare).
def check_one_sense(spec, data)
  target = data.dig("meaning", "target_language_version").to_h
  definition = target["primary_meaning"].to_s
  hint = data.dig("short_gloss", "disambiguator").to_s
  examples = Array(target["example_sentences"]).map { |e| e["sentence"].to_s }
  hit = ->(field, text) { Array(spec[field]).filter_map { |re| text[Regexp.new(re, Regexp::IGNORECASE)] }.first }

  problems = []
  problems << "a la definición le falta la idea" if spec["definition"] && hit.("definition", definition).nil?
  if (found = hit.("not_definition", definition)) then problems << "la definición trae #{found.inspect}" end
  if (found = hit.("not_disambiguator", hint)) then problems << "la seña trae #{found.inspect}" end
  mixed = examples.select { |sentence| hit.("not_examples", sentence) }
  problems << "ejemplos de otro sentido: #{mixed.inspect}" if mixed.any?
  # readings: la oración admite varias lecturas; vale cualquiera, sin mezclarlas (cuenta la que mejor le va)
  problems + Array(spec["readings"]).map { |reading| check_one_sense(reading, data) }.min_by(&:size).to_a
end

# La frase de la oración copiada en vez de traducida ("he had his car stolen"). Una sola palabra puede escribirse
# igual en los dos idiomas. Solo en las comparaciones de orden: bin/regression la mira caso por caso (`form`).
def check_copied_form(spec, data)
  form, sentence = [ data["form_translation"], spec["sentence"] ].map { |text| text.to_s.downcase.scan(/[[:alnum:]]+/).join(" ") }
  form.include?(" ") && " #{sentence} ".include?(" #{form} ") ? [ "la frase vino sin traducir: #{form.inspect}" ] : []
end

# Textos en el idioma equivocado (una definición de portugués escrita en español). Cuenta palabras muy comunes de
# cada idioma, también las compartidas; si otro idioma no gana por dos o más no opina, así que se le escapan los cortos.
# Solo en las comparaciones: es un indicio que se confirma leyendo.
COMMON_WORDS = {
  "es" => %w[el la los las un una de del al que y e o u con sin para por en es se su lo le me te no ni ya más muy como cuando alguien algo hacer está ser persona otra mucha mucho suerte ha han esta esa],
  "en" => %w[the a an of to and or with without for from in on by is are be it you your when someone something that not very here because am my i],
  "fr" => %w[le la les un une de des du au que qui et ou avec sans pour par en dans est se son sa quand quelqu quelque chose ne pas plus très je me te ce on il elle],
  "pt" => %w[o a os as um uma de do da dos em no na que e ou com sem para por é se seu sua lo me te não mais muito quando alguém algo fazer você ser foi],
  "it" => %w[il la lo gli le un una di del della che chi e o con senza per in è si suo non più molto come quando qualcuno qualcosa fare essere ha mi ti],
  "de" => %w[der die das den dem ein eine einen einer und oder mit ohne für von zu in auf ist es man wenn jemand jemanden etwas nicht sehr sich ich dir viel]
}.freeze

def wrong_language(text, code)
  words = text.to_s.gsub(/'[^']*'|«[^»]*»|"[^"]*"/, " ").downcase.scan(/[[:alpha:]]+/)
  scores = COMMON_WORDS.transform_values { |common| words.count { |w| common.include?(w) } }
  best, hits = scores.max_by { |_code, n| n }
  best if best != code && hits >= 2 && hits >= scores[code] + 2
end

def check_languages(spec, data)
  target = data.dig("meaning", "target_language_version").to_h
  native = data.dig("meaning", "native_language_version").to_h
  texts = [ [ "la seña", data.dig("short_gloss", "disambiguator"), "target" ], [ "la definición", target["primary_meaning"], "target" ],
            [ "la nota", target["contextual_meaning"], "target" ], [ "la definición en tu idioma", native["primary_meaning"], "native" ],
            [ "la traducción de las opciones", Array(data["translation_options"]).map { |op| op["native_translation"] }.join(". "), "native" ] ]
  texts.filter_map { |name, text, side| (found = wrong_language(text, spec[side])) && "#{name} vino en #{found}" }
end

# Los avisos de cada opción (cases_order.yml, `labels`): si sale una que cumple `phrase`, los trae
def check_labels(spec, options)
  Array(spec["labels"]).flat_map do |label|
    options.select { |op| op["target_phrase"].to_s.match?(Regexp.new(label["phrase"], Regexp::IGNORECASE)) }.flat_map do |op|
      missing = []
      missing << "sin aviso (#{label['registers'].join('/')})" if label["registers"] && (label["registers"] & Array(op["registers"])).empty?
      missing << "región #{op['region'].inspect}" if label["region"] && !op["region"].to_s.match?(Regexp.new(label["region"], Regexp::IGNORECASE))
      missing.map { |what| "#{op['target_phrase'].inspect} #{what}" }
    end
  end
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
  problems.concat(check_labels(spec, options))
  problems << "trae significado (caso «¿qué quiere decir?»)" if data["meaning"].present?
  problems << "trae seña o traducción en la cabeza" if data["short_gloss"].to_h.values.any?(&:present?)
  problems
end
