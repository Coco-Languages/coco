# bin/regression: los casos de script/regression/cases.yml contra la IA de verdad (AiDictionary.lookup,
# no escribe en la base), comparados con su respuesta esperada y con la corrida anterior.
# Corre antes de mergear cualquier cambio de prompt o modelo (coco-hq/decisions.md: sin preguntar
# mientras cueste < $1; ~26 llamadas completas ≈ $0.55). Sale con 1 si algún caso falla.
# Salida: tabla en pantalla + tmp/regression/<fecha>.md; tmp/regression/last.json es la anterior.
require "yaml"

# DRY_RUN=1: sin API key, con la respuesta enlatada, para probar el script (gratis; casi todo falla)
DRY = ENV["DRY_RUN"] == "1"
abort "Falta ANTHROPIC_API_KEY (sin ella todo sería la respuesta enlatada)." if AiDictionary.api_key.blank? && !DRY

CASES = YAML.load_file(Rails.root.join("script/regression/cases.yml"))
MAX_CALLS = 40 # ~$0.85: el tope de $1 sin preguntar
abort "#{CASES.size} casos pasan el tope de #{MAX_CALLS} llamadas (~$1): pedir OK a Michael." if CASES.size > MAX_CALLS

ONLY = ENV["ONLY"].to_s.split(",").map(&:strip)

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

key = ->(spec) { "#{spec['target']}|#{spec['word']}|#{spec['sentence']}" }
results = {}
tokens = { "input" => 0, "output" => 0 }
CASES.each do |spec|
  next if ONLY.any? && !ONLY.include?(spec["word"])

  print "#{spec['word']}… "
  result = DRY ? AiDictionary.test_response(spec["word"]) : AiDictionary.lookup(word_or_phrase: spec["word"], context_sentence: spec["sentence"],
                               target_language: Language::OFFERED.fetch(spec["target"]),
                               native_language: Language::OFFERED.fetch(spec["native"]))
  usage = result.meta["usage"].to_h
  tokens["input"] += usage["input_tokens"].to_i
  tokens["output"] += usage["output_tokens"].to_i
  problems = check(spec, result.data, spec["word"])
  gloss = result.data["short_gloss"].to_h
  results[key.(spec)] = { "spec" => spec, "problems" => problems, "lemma" => result.data["lemma"],
                          "gloss" => [ gloss["disambiguator"], gloss["translation"] ].compact.join(" · ") }
  puts problems.empty? ? "✅" : "❌ #{problems.join('; ')}"
rescue StandardError => e
  results[key.(spec)] = { "spec" => spec, "problems" => [ "ERROR #{e.class}: #{e.message.truncate(80)}" ], "gloss" => "" }
  puts "💥 #{e.message.truncate(80)}"
end

dir = Rails.root.join(DRY ? "tmp/regression-dry" : "tmp/regression")
FileUtils.mkdir_p(dir)
last_path = dir.join("last.json")
last = last_path.exist? ? JSON.parse(last_path.read) : {}
changed = results.filter_map do |k, r|
  before = last[k]
  next if before.nil? || before["problems"].empty? == r["problems"].empty?

  "#{r['spec']['word']}: #{before['problems'].empty? ? 'pasaba, ahora falla' : 'fallaba, ahora pasa'}"
end

failed = results.values.reject { |r| r["problems"].empty? }
summary = "#{results.size - failed.size} de #{results.size} bien · modelo #{AiDictionary.model} · " \
          "#{tokens['input']} tokens de entrada, #{tokens['output']} de salida"
out = +"# Regresión — #{Time.now.strftime('%Y-%m-%d %H:%M')}\n\n#{summary}\n\n"
out << "Cambios contra la anterior: #{changed.any? ? changed.join(', ') : 'ninguno'}\n\n"
out << "| | Buscado | Oración | Lema | Gloss | Problemas |\n|---|---|---|---|---|---|\n"
results.each_value do |r|
  s = r["spec"]
  out << "| #{r['problems'].empty? ? '✅' : '❌'} | #{s['word']} (#{s['target']}) | #{s['sentence']} | #{r['lemma']} | " \
         "#{r['gloss']} | #{r['problems'].join('; ')} |\n"
end
path = dir.join("#{Time.now.strftime('%Y%m%d-%H%M')}.md")
File.write(path, out)
last_path.write(JSON.pretty_generate(last.merge(results)))

puts "\n#{summary}"
puts "Cambios contra la anterior: #{changed.any? ? changed.join(', ') : 'ninguno'}"
puts "Detalle: #{path}"
exit(failed.empty? ? 0 : 1)
