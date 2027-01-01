# Cómo se busca cada caso de cases.yml y lo que se espera de él (lo usan run.rb y compare.rb).
require "yaml"

# El commit con que se corrió, y "+cambios" si había cambios sin commitear en app/ o script/ (el prompt
# de esa corrida puede no ser el del commit: para eso está también la huella del prompt)
def git_version
  sha = `git -C #{Rails.root} rev-parse --short HEAD 2>/dev/null`.strip
  dirty = `git -C #{Rails.root} status --porcelain -- app script 2>/dev/null`.strip.present?
  sha.presence && "#{sha}#{'+cambios' if dirty}"
end

# Los argumentos de AiDictionary.lookup, como los manda la app: siempre con su pestaña (mode_hint)
def lookup_args(spec)
  { word_or_phrase: spec["word"], context_sentence: spec["sentence"],
    target_language: Language::OFFERED.fetch(spec["target"]), native_language: Language::OFFERED.fetch(spec["native"]),
    mode_hint: spec["mode"] || (spec["case"] == "native_language" ? "expression" : "meaning") }
end

# sin los signos de los bordes: «¿qué onda?» es el mismo lema que «qué onda»
def bare(text) = text.to_s.gsub(/\A[^[:alnum:]]+|[^[:alnum:]]+\z/, "")

def check(spec, data, word)
  problems = []
  expected_case = spec["case"] || "target_language"
  problems << "caso #{data['detected_case']}" if data["detected_case"] != expected_case
  return problems + check_options(spec, data) if expected_case == "native_language"
  return problems if expected_case != "target_language"

  # una respuesta en idioma meta no trae opciones de "¿cómo digo?" (que no se mezclen los dos casos)
  problems << "trae opciones de «¿cómo digo?»" if Array(data["translation_options"]).any?

  lemma = data["lemma"].to_s.downcase
  problems << "lema #{lemma.inspect}" if spec["lemma"] && spec["lemma"].none? { |l| bare(l).casecmp?(bare(lemma)) }
  unit = data["analyzed_unit"].to_s.downcase
  problems << "unidad #{unit.inspect}" if spec["unit"] && !unit.include?(spec["unit"].downcase)
  form = data["form_translation"].to_s
  problems << "forma vista #{form.inspect}" if spec["form"] && spec["form"].none? { |re| form.match?(Regexp.new(re, Regexp::IGNORECASE)) }
  registers = Array(data["register"]).map(&:to_s)
  problems << "registro #{registers.inspect}" if spec["register"] && (spec["register"] & registers).empty?
  gloss = data.dig("short_gloss", "translation").to_s.downcase
  problems << "gloss #{gloss.inspect}" if spec["gloss"] && spec["gloss"].none? { |g| gloss.include?(g.downcase) }
  # la definición es el frente de la carta: no delata la palabra, en ninguna de las dos versiones (DefinitionLeak)
  meaning = data["meaning"].to_h
  used = DefinitionLeak.find(meaning.dig("target_language_version", "primary_meaning"), [ data["lemma"], word ]) ||
         DefinitionLeak.find(meaning.dig("native_language_version", "primary_meaning"), [ data["lemma"], word ], single_words: false)
  problems << "la definición usa #{used.inspect}" if used
  problems + check_usage_note(spec, data) + check_languages(spec, data) + check_one_sense(spec, data)
end

# «Cómo se usa» (usage_note): usage_note: false = la acepción no tiene nada que avisar (casi todas); una lista de
# regex = la nota existe y dice alguna. Si es útil o repite la definición no lo juzga una regex: run.rb las lista
# todas para leerlas (Michael, 2026-12-28: la calidad decide, no el porcentaje).
def check_usage_note(spec, data)
  return [] unless spec.key?("usage_note")

  note = data.dig("meaning", "target_language_version", "usage_note").to_s
  if spec["usage_note"] == false
    note.blank? ? [] : [ "nota de uso de más: #{note.inspect}" ]
  elsif note.blank?
    [ "sin nota de uso" ]
  elsif Array(spec["usage_note"]).none? { |re| note.match?(Regexp.new(re, Regexp::IGNORECASE)) }
    [ "la nota de uso no dice #{spec['usage_note'].inspect}: #{note.inspect}" ]
  else
    []
  end
end

# Cada texto en el idioma que le toca (a los nativos de español les llegaba en español la definición de una palabra
# en francés). Cuenta las palabras muy comunes de cada idioma y avisa si gana el del otro lado, español o inglés, que
# son los que se cuelan. Medido con textos ya calificados (coco-hq/scripts/detector_idioma): encuentra 153 de 157
# malos sin falsas alarmas en 2721 buenos. La app no la usa: solo avisa aquí.
COMMON_WORDS = YAML.load_file(File.join(__dir__, "common_words.yml")).transform_values { |words| words.split.to_set }.freeze
QUOTED = /«[^»]*»|“[^”]*”|"[^"]*"|(?<![[:alnum:]])'[^']+'(?![[:alnum:]])|‘[^’]*’/

def wrong_language(text, expected, other)
  plain = text.to_s.gsub(QUOTED, " ") # lo citado va en el otro idioma a propósito
  plain = text.to_s if plain.scan(/[[:alnum:]]+/).size < 2
  words = plain.downcase.scan(/[[:alpha:]]+/)
  hits = ->(code) { words.count { |word| COMMON_WORDS.fetch(code).include?(word) } }
  found = ([ other, "es", "en" ].uniq - [ expected ]).max_by(&hits)
  found if hits.(found) > hits.(expected)
end

def check_languages(spec, data)
  target = data.dig("meaning", "target_language_version").to_h
  native = data.dig("meaning", "native_language_version").to_h
  fields = { "la definición" => "primary_meaning", "la nota" => "contextual_meaning", "«viene de»" => "base_meaning", "la conexión" => "base_connection" }
  texts = [ [ "la seña", data.dig("short_gloss", "disambiguator"), "target", "native" ] ]
  fields.each { |name, key| texts << [ name, target[key], "target", "native" ] << [ "#{name} en tu idioma", native[key], "native", "target" ] }
  texts.filter_map do |name, text, side, other|
    found = wrong_language(text, spec[side], spec[other])
    "idioma: #{name} vino en #{found}" if found
  end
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

# Una entrada entera en Markdown, para juzgarla a mano (bin/regression -entradas.md, bin/compare): las dos
# versiones de cada texto, los ejemplos con su traducción y «Cómo se usa». nil = sin respuesta.
def entry_markdown(d)
  return "  _(sin respuesta)_\n" unless d

  t = d.dig("meaning", "target_language_version").to_h
  n = d.dig("meaning", "native_language_version").to_h
  g = d["short_gloss"].to_h
  both = ->(field) { [ t[field], n[field] ].compact_blank.uniq.join(" / ") }
  tags = [ d["frequency_level"] && "banda #{d['frequency_level']}", Array(d["register"]).join("/").presence,
           d["region"], d["understood_by"], t["commonality"] ].compact_blank.join(" · ")
  lines = [ "**#{d['lemma'] || d['analyzed_unit']}** (#{d['detected_case']}) — #{[ g['disambiguator'], g['translation'] ].compact_blank.join(' · ')}",
            d["analyzed_unit"].presence && "Unidad: #{d['analyzed_unit']}",
            d["form_translation"].presence && "Forma vista: #{d['form_translation']}",
            tags.presence && "Etiquetas: #{tags}",
            d["brief_meaning"].presence && "Breve: #{d['brief_meaning']}",
            t["primary_meaning"].presence && "Significado: #{t['primary_meaning']}",
            n["primary_meaning"].presence && "En tu idioma: #{n['primary_meaning']}",
            both.("contextual_meaning").presence && "En esta oración: #{both.('contextual_meaning')}",
            both.("base_meaning").presence && "Viene de: #{both.('base_meaning')}#{" (#{both.('base_connection')})" if both.('base_connection').present?}",
            t["usage_note"].presence && "Cómo se usa: #{t['usage_note']}",
            n["usage_note"].presence && "Cómo se usa (en tu idioma): #{n['usage_note']}",
            # todos: el primero puede ser del sentido correcto y los demás de otro
            *Array(t["example_sentences"]).map { |e| "Ejemplo: #{e.is_a?(Hash) ? e.values.compact.join(' — ') : e}" },
            *Array(d["translation_options"]).map do |o|
              tags = [ "banda #{o['frequency_level']}", Array(o["registers"]).join("/").presence, o["region"].presence ].compact.join(", ")
              "Opción: #{o['target_phrase']} (#{o['fit']}, #{tags}) — #{o['native_translation']}" \
                "#{" · #{o['usage_note_target_lang']}" if o['usage_note_target_lang'].present?}" \
                "#{" · #{o['usage_note_native_lang']}" if o['usage_note_native_lang'].present?}" \
                "#{" · «#{o['sentence_in_target']}»" if o['sentence_in_target'].present?}"
            end ]
  lines.compact_blank.map { |l| "  - #{l}" }.join("\n") + "\n"
end
