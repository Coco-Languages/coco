# bin/regression: los casos de script/regression/cases.yml contra la IA de verdad (AiDictionary.lookup,
# no escribe en la base), comparados con su respuesta esperada y con la corrida anterior.
# Corre antes de mergear cualquier cambio de prompt o modelo (coco-hq/decisions.md: sin preguntar
# mientras cueste < $1; 75 llamadas completas ≈ $0.65). Sale con 1 si algún caso falla,
# salvo los marcados `known` en cases.yml (limitaciones conocidas), que se listan aparte.
#
# Salida, en tmp/regression/ (no se sube; last.json es la anterior, para "Cambios contra la anterior"):
#   <fecha>.md           el resumen: tabla, cambios, limitaciones y todas las notas de «Cómo se usa»
#   <fecha>.json         TODO lo que devolvió la IA, ya pagado (Michael, 2026-12-28): cada respuesta entera (las dos
#                        versiones, ejemplos, notas), su meta (modelo, segundos, tokens, stop_reason) y los problemas;
#                        arriba, la corrida (modelo, huella del prompt, commit, tokens)
#   <fecha>-entradas.md  cada entrada completa, para juzgarla a mano (como las de bin/compare)
#
#   RECHECK=tmp/regression/<fecha>.json  vuelve a correr los chequeos de Ruby (cases.yml y checks.rb de hoy) sobre
#                        las respuestas guardadas, sin llamar a la API (gratis). Escribe <fecha>-recheck-<hoy>.md y
#                        -entradas.md; no toca last.json. Los casos nuevos (sin respuesta guardada) se saltan.
#   ARCHIVE=1            al terminar, copia los tres archivos a coco-hq/scripts/shakedown-out/regression-<fecha>*
#                        para subirlos (una corrida que importa). ARCHIVE=tmp/regression/<fecha>.json archiva una
#                        corrida ya hecha, sin correr nada.
#   ONLY=pedo,banco      solo esos casos. DRY_RUN=1: sin API key, con la respuesta enlatada (gratis; casi todo falla).
require "yaml"
require_relative "checks"

DRY = ENV["DRY_RUN"] == "1"
RECHECK = ENV["RECHECK"].presence
ARCHIVE = ENV["ARCHIVE"].presence
DIR = Rails.root.join(DRY ? "tmp/regression-dry" : "tmp/regression")
FileUtils.mkdir_p(DIR)

# El commit con que se corrió, y "+cambios" si había cambios sin commitear en app/ o script/ (el prompt
# de esa corrida puede no ser el del commit: para eso está también la huella del prompt)
def git_version
  sha = `git -C #{Rails.root} rev-parse --short HEAD 2>/dev/null`.strip
  dirty = `git -C #{Rails.root} status --porcelain -- app script 2>/dev/null`.strip.present?
  sha.presence && "#{sha}#{'+cambios' if dirty}"
end

# Copia una corrida (su .md, .json y -entradas.md) a coco-hq, para subirla con git.
def archive!(json_path)
  json_path = Pathname(json_path)
  hq = Rails.root.join("../coco-hq/scripts/shakedown-out")
  abort "No encuentro coco-hq al lado (#{hq}): no se archivó." unless hq.directory?

  stamp = json_path.basename(".json").to_s
  files = [ json_path, json_path.sub_ext(".md"), json_path.dirname.join("#{stamp}-entradas.md") ].select(&:exist?)
  files.each { |file| FileUtils.cp(file, hq.join("regression-#{file.basename}")) }
  puts "\nArchivado en coco-hq: #{files.map { |f| "regression-#{f.basename}" }.join(', ')}"
  puts "Para subirlo: cd ../coco-hq && git add scripts/shakedown-out && git commit -m \"Regresión #{stamp}\" && git push"
end

if ARCHIVE && ARCHIVE != "1"
  archive!(ARCHIVE)
  exit
end

CASES = YAML.load_file(Rails.root.join("script/regression/cases.yml"))
MAX_CALLS = 80 # ~$0.70 con Sonnet 5.5 (0,8 centavos por llamada con la caché caliente, medido el 25/12): bajo el tope de $1 sin preguntar
ONLY = ENV["ONLY"].to_s.split(",").map(&:strip)
key = ->(spec) { "#{spec['target']}|#{spec['word']}|#{spec['sentence']}" }

if RECHECK
  saved = JSON.parse(File.read(RECHECK))
  abort "#{RECHECK} no es una corrida completa (es de antes del 28/12: solo guardaba los problemas)." unless saved["cases"]
  saved_cases = saved["cases"]
  run = saved["run"].merge("rechecked_at" => Time.now.iso8601, "rechecked_with" => git_version)
else
  abort "Falta ANTHROPIC_API_KEY (sin ella todo sería la respuesta enlatada)." if AiDictionary.api_key.blank? && !DRY
  abort "#{CASES.size} casos pasan el tope de #{MAX_CALLS} llamadas (~$1): pedir OK a Michael." if CASES.size > MAX_CALLS

  run = { "started_at" => Time.now.iso8601, "model" => AiDictionary.model, "prompt" => AiDictionary::PROMPT_FINGERPRINT,
          "commit" => git_version, "dry_run" => DRY, "only" => ONLY.presence }
end

results = {}
tokens = Hash.new(0)
skipped = []
CASES.each do |spec|
  next if ONLY.any? && !ONLY.include?(spec["word"])

  k = key.(spec)
  if RECHECK
    stored = saved_cases[k]
    unless stored
      skipped << spec["word"]
      next
    end
    data, meta = stored["data"], stored["meta"].to_h
    print "#{spec['word']}… "
    if data.nil? # esa llamada falló al correr: sigue contando como fallo
      results[k] = stored.merge("spec" => spec)
      puts "💥 #{stored['problems'].join('; ').truncate(80)}"
      next
    end
  else
    print "#{spec['word']}… "
    result = DRY ? AiDictionary.test_response(spec["word"]) : AiDictionary.lookup(**lookup_args(spec))
    data, meta = result.data, result.meta
  end
  usage = meta["usage"].to_h
  %w[input_tokens cache_creation_input_tokens cache_read_input_tokens output_tokens].each { |kind| tokens[kind] += usage[kind].to_i }
  problems = check(spec, data, spec["word"])
  gloss = data["short_gloss"].to_h
  results[k] = { "spec" => spec, "problems" => problems, "lemma" => data["lemma"],
                 "gloss" => [ gloss["disambiguator"], gloss["translation"] ].compact.join(" · "),
                 "usage_note" => data.dig("meaning", "target_language_version", "usage_note").to_s,
                 "data" => data, "meta" => meta }
  puts problems.empty? ? "✅" : "❌ #{problems.join('; ')}"
rescue StandardError => e
  results[k] = { "spec" => spec, "problems" => [ "ERROR #{e.class}: #{e.message.truncate(200)}" ], "gloss" => "", "data" => nil, "meta" => nil }
  puts "💥 #{e.message.truncate(80)}"
end

# Contra qué se compara: una corrida nueva, contra la anterior (last.json); una revisión, contra lo que
# dijeron sus propios chequeos cuando se corrió
last_path = DIR.join("last.json")
last = if RECHECK then saved_cases
       elsif last_path.exist? then JSON.parse(last_path.read)
       else {}
       end
changed = results.filter_map do |k, r|
  before = last[k]
  next if before.nil? || before["problems"].empty? == r["problems"].empty?

  "#{r['spec']['word']}: #{before['problems'].empty? ? 'pasaba, ahora falla' : 'fallaba, ahora pasa'}"
end
against = RECHECK ? "los chequeos de esa corrida" : "la anterior"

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
seconds = results.values.filter_map { |r| r.dig("meta", "seconds") }.map(&:to_f)
summary = "#{passed} de #{results.size} bien, #{failed.size} fallos, #{still.size} limitaciones conocidas · modelo #{run['model']} · " \
          "prompt #{run['prompt']} · commit #{run['commit']} · " \
          "tokens: #{tokens['input_tokens']} de entrada, #{tokens['cache_creation_input_tokens']} escritos en caché, " \
          "#{tokens['cache_read_input_tokens']} leídos de caché, #{tokens['output_tokens']} de salida" \
          "#{" · #{(seconds.sum / seconds.size).round(1)} s por llamada (la más lenta, #{seconds.max} s)" if seconds.any?}"
title = RECHECK ? "Revisión sin API de la corrida del #{run['started_at']} (#{Time.now.strftime('%Y-%m-%d %H:%M')})" :
                  "Regresión — #{Time.now.strftime('%Y-%m-%d %H:%M')}"
out = +"# #{title}\n\n#{summary}\n\n"
out << "Saltados (sin respuesta guardada): #{skipped.join(', ')}\n\n" if skipped.any?
out << "Cambios contra #{against}: #{changed.any? ? changed.join(', ') : 'ninguno'}\n\n"
out << "#{limits}\n\n"
out << "| | Buscado | Oración | Lema | Gloss | Problemas |\n|---|---|---|---|---|---|\n"
icon = ->(r) { r["problems"].empty? ? "✅" : (still.include?(r) ? "🟡" : "❌") }
results.each_value do |r|
  s = r["spec"]
  out << "| #{icon.(r)} | #{s['word']} (#{s['target']}) | #{s['sentence']} | #{r['lemma']} | " \
         "#{r['gloss']} | #{r['problems'].join('; ')} |\n"
end
# «Cómo se usa»: todas, para leerlas. Lo que importa es si cada una sirve o repite la definición o los ejemplos
# (Michael, 2026-12-28), no cuántas hay
defined = results.values.select { |r| r["lemma"].present? }
notes = defined.select { |r| r["usage_note"].present? }
out << "\n## «Cómo se usa»: #{notes.size} de #{defined.size} acepciones\n\n"
out << "¿Sirve, o repite la definición o los ejemplos?\n\n"
notes.each { |r| out << "- **#{r['lemma']}** («#{r['spec']['sentence']}»): #{r['usage_note']}\n" }

# cada entrada entera, con sus problemas arriba, para leerla sin abrir el .json
entries = +"# Entradas completas — #{title}\n\n#{summary}\n"
results.each_value do |r|
  s, meta = r["spec"], r["meta"].to_h
  usage = meta["usage"].to_h
  entries << "\n## #{icon.(r)} #{s['word']} (#{s['target']} → #{s['native']}) «#{s['sentence']}»\n\n"
  entries << "Problemas: #{r['problems'].join('; ')}\n\n" if r["problems"].any?
  entries << entry_markdown(r["data"])
  entries << "  - _#{[ meta['model'], meta['seconds'] && "#{meta['seconds']} s", meta['head_seconds'] && "cabeza #{meta['head_seconds']} s",
                      usage.any? && "#{usage['input_tokens'].to_i + usage['cache_read_input_tokens'].to_i + usage['cache_creation_input_tokens'].to_i} tokens de entrada, " \
                                    "#{usage['output_tokens']} de salida", meta['stop_reason'] ].compact_blank.join(' · ')}_\n" if meta.any?
end

stamp = RECHECK ? "#{File.basename(RECHECK, '.json')}-recheck-#{Time.now.strftime('%Y%m%d-%H%M')}" : Time.now.strftime("%Y%m%d-%H%M")
path = DIR.join("#{stamp}.md")
File.write(path, out)
File.write(DIR.join("#{stamp}-entradas.md"), entries)
unless RECHECK
  run["finished_at"] = Time.now.iso8601
  run["tokens"] = tokens
  File.write(DIR.join("#{stamp}.json"), JSON.pretty_generate("run" => run, "cases" => results))
  # last.json, sin las respuestas: solo lo que hace falta para "Cambios contra la anterior"
  last_path.write(JSON.pretty_generate(last.merge(results.transform_values { |r| r.except("data", "meta") })))
end

puts "\n#{summary}"
puts "Saltados (sin respuesta guardada): #{skipped.join(', ')}" if skipped.any?
puts "Cambios contra #{against}: #{changed.any? ? changed.join(', ') : 'ninguno'}"
puts limits
puts "«Cómo se usa»: #{notes.size} de #{defined.size} (están todas en el resumen, para leerlas)"
puts "Resumen: #{path}"
puts "Entradas completas: #{DIR.join("#{stamp}-entradas.md")}"
puts "Todo en crudo (para RECHECK=): #{DIR.join("#{stamp}.json")}" unless RECHECK
archive!(DIR.join("#{stamp}.json")) if ARCHIVE == "1" && !RECHECK
exit(failed.empty? ? 0 : 1)
