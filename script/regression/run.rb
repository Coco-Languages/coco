# bin/regression: los casos de script/regression/cases.yml contra la IA de verdad (AiDictionary.lookup,
# no escribe en la base), comparados con su respuesta esperada y con la corrida anterior.
# Corre antes de mergear cualquier cambio de prompt o modelo (coco-hq/decisions.md: sin preguntar
# mientras cueste < $1; 75 llamadas completas ≈ $0.65). Sale con 1 si algún caso falla,
# salvo los marcados `known` en cases.yml (limitaciones conocidas), que se listan aparte.
# Salida: tabla en pantalla + tmp/regression/<fecha>.md; tmp/regression/last.json es la anterior.
require "yaml"
require_relative "checks"

# DRY_RUN=1: sin API key, con la respuesta enlatada, para probar el script (gratis; casi todo falla)
DRY = ENV["DRY_RUN"] == "1"
abort "Falta ANTHROPIC_API_KEY (sin ella todo sería la respuesta enlatada)." if AiDictionary.api_key.blank? && !DRY

CASES = YAML.load_file(Rails.root.join("script/regression/cases.yml"))
MAX_CALLS = 80 # ~$0.70 con Sonnet 5.5 (0,8 centavos por llamada con la caché caliente, medido el 25/12): bajo el tope de $1 sin preguntar
abort "#{CASES.size} casos pasan el tope de #{MAX_CALLS} llamadas (~$1): pedir OK a Michael." if CASES.size > MAX_CALLS

ONLY = ENV["ONLY"].to_s.split(",").map(&:strip)

key = ->(spec) { "#{spec['target']}|#{spec['word']}|#{spec['sentence']}" }
results = {}
tokens = Hash.new(0)
CASES.each do |spec|
  next if ONLY.any? && !ONLY.include?(spec["word"])

  print "#{spec['word']}… "
  result = DRY ? AiDictionary.test_response(spec["word"]) : AiDictionary.lookup(**lookup_args(spec))
  usage = result.meta["usage"].to_h
  %w[input_tokens cache_creation_input_tokens cache_read_input_tokens output_tokens].each { |kind| tokens[kind] += usage[kind].to_i }
  problems = check(spec, result.data, spec["word"])
  gloss = result.data["short_gloss"].to_h
  results[key.(spec)] = { "spec" => spec, "problems" => problems, "lemma" => result.data["lemma"],
                          "gloss" => [ gloss["disambiguator"], gloss["translation"] ].compact.join(" · "),
                          "usage_note" => result.data.dig("meaning", "target_language_version", "usage_note").to_s }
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

# las limitaciones conocidas fallan sin tapar un fallo nuevo; un ERROR no es una limitación
known, expected = results.values.partition do |r|
  r["spec"]["known"] && r["problems"].all? { |p| !p.start_with?("ERROR") && p.match?(r["spec"]["known_if"].to_s) }
end
failed = expected.reject { |r| r["problems"].empty? }
still, fixed = known.partition { |r| r["problems"].any? }
name = ->(r) { "«#{r['spec']['sentence']}»" }
limits = "Limitaciones conocidas: #{still.any? ? still.map { |r| "#{name.(r)} (#{r['spec']['known']})" }.join(', ') : 'ninguna falló'}"
limits += "\nYa pasan (confirmar con REPEAT=3 y quitar `known`): #{fixed.map(&name).join(', ')}" if fixed.any?
passed = results.values.count { |r| r["problems"].empty? }
summary = "#{passed} de #{results.size} bien, #{failed.size} fallos, #{still.size} limitaciones conocidas · modelo #{AiDictionary.model} · " \
          "tokens: #{tokens['input_tokens']} de entrada, #{tokens['cache_creation_input_tokens']} escritos en caché, " \
          "#{tokens['cache_read_input_tokens']} leídos de caché, #{tokens['output_tokens']} de salida"
out = +"# Regresión — #{Time.now.strftime('%Y-%m-%d %H:%M')}\n\n#{summary}\n\n"
out << "Cambios contra la anterior: #{changed.any? ? changed.join(', ') : 'ninguno'}\n\n"
out << "#{limits}\n\n"
out << "| | Buscado | Oración | Lema | Gloss | Problemas |\n|---|---|---|---|---|---|\n"
results.each_value do |r|
  s = r["spec"]
  out << "| #{r['problems'].empty? ? '✅' : (still.include?(r) ? '🟡' : '❌')} | #{s['word']} (#{s['target']}) | #{s['sentence']} | #{r['lemma']} | " \
         "#{r['gloss']} | #{r['problems'].join('; ')} |\n"
end
# «Cómo se usa»: todas, para leerlas. Lo que importa es si cada una sirve o repite la definición o los ejemplos
# (Michael, 2026-12-28), no cuántas hay
defined = results.values.select { |r| r["lemma"].present? }
notes = defined.select { |r| r["usage_note"].present? }
out << "\n## «Cómo se usa»: #{notes.size} de #{defined.size} acepciones\n\n"
out << "¿Sirve, o repite la definición o los ejemplos?\n\n"
notes.each { |r| out << "- **#{r['lemma']}** («#{r['spec']['sentence']}»): #{r['usage_note']}\n" }
path = dir.join("#{Time.now.strftime('%Y%m%d-%H%M')}.md")
File.write(path, out)
last_path.write(JSON.pretty_generate(last.merge(results)))

puts "\n#{summary}"
puts "Cambios contra la anterior: #{changed.any? ? changed.join(', ') : 'ninguno'}"
puts limits
puts "«Cómo se usa»: #{notes.size} de #{defined.size} (están todas en el detalle, para leerlas)"
puts "Detalle: #{path}"
exit(failed.empty? ? 0 : 1)
