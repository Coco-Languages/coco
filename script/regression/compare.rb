# bin/compare: los mismos casos de cases.yml contra varios modelos (Claude y OpenAI), con el mismo
# prompt y schema, para comparar acierto, segundos y costo. No escribe en la base ni toca last.json.
#
#   MODELS=claude-sonnet-5-5,gpt-6.1-sol,gpt-6.1-sol:low bin/compare
#
# - Un modelo que empieza con "claude" va por AiDictionary.lookup tal cual corre en la app (sin
#   thinking); "claude-sonnet-5-5:low" lo hace pensar a ese esfuerzo (low, medium, high).
#   Cualquier otro va por OpenAiDictionary (necesita OPENAI_API_KEY); ":esfuerzo" al final fija el
#   razonamiento de OpenAI (none, minimal, low, medium, high: según el modelo).
# - "@nombre" al final prueba otro prompt: script/regression/prompts/<nombre>.txt en vez del de la
#   app ("claude-sonnet-5-5@lean", "claude-sonnet-5-5:medium@lean"). prompts/main-20261113.txt es el
#   de main antes de coco#72 y main-20261225.txt el de antes de "una acepción por entrada", para medir un cambio de prompt contra el anterior en la misma corrida.
# - REPEAT=3 corre cada caso 3 veces (para ver si un acierto es suerte): la tabla dice cuántas
#   palabras salieron bien 3 de 3, 2 de 3, 1 de 3 y 0 de 3.
# - ONLY=fristalero,chamba corre solo esos casos; SET=dificiles o SET=sentidos, los marcados así en
#   cases.yml; SET=-sentidos, todos menos esos.
# - BLIND=1, para juzgar la calidad a mano sin saber qué respuesta es de quién: la pantalla no dice cómo
#   va cada una y sale <fecha>-ciega.md con todas las respuestas (todas las repeticiones), en orden al azar y sin
#   modelo, prompt ni ✅/❌. Lo que lo revela lleva "clave" en el nombre: no se abre ni se sube a
#   coco-hq hasta que las notas estén escritas y subidas.
# - Cada fallo es "inventa" (respondió segura algo que no es) o "no sabe" (dijo que no la reconoce,
#   unrecognizable): lo segundo es honesto, lo primero es el error caro.
# - Cabeza = segundos hasta tener unidad, lema, gloss y banda (streaming, como la app); total = todo.
# - Precios por millón de tokens en PRICES; los de OpenAI salen de agregadores (nov 2026) y pueden
#   estar mal: PRICES_OVERRIDE="gpt-6.1-sol=2/10" los corrige.
# - Más de MAX_CALLS llamadas (~$1) pide CONFIRM=1: es un gasto que Michael aprueba.
# Salida: tabla en pantalla + coco-hq/scripts/shakedown-out/compare-<fecha>.md (+ -entradas.md y .json).
require "yaml"
require_relative "checks"
require_relative "openai_dictionary"

PRICES = {
  # Anthropic (claude-api skill, 2026-11-03): entrada / salida
  "claude-haiku-5-5" => [0.10, 0.50], "claude-sonnet-5-5" => [2.0, 10.0],
  "claude-opus-5-5" => [4.0, 20.0], "claude-fable-5-2" => [8.0, 40.0],
  # OpenAI (agregadores, nov 2026: verificar en la página de precios de OpenAI)
  "gpt-6-astra" => [10.0, 50.0], "gpt-6.1-sol" => [2.0, 10.0], "gpt-6.1-terra" => [1.0, 5.0], "gpt-6-luna" => [0.10, 0.50]
}.merge(ENV["PRICES_OVERRIDE"].to_s.split(",").to_h { |pair| m, p = pair.split("="); [ m.strip, p.split("/").map(&:to_f) ] })

MODELS = ENV.fetch("MODELS", "claude-sonnet-5-5").split(",").map(&:strip)
ONLY = ENV["ONLY"].to_s.split(",").map(&:strip)
MAX_CALLS = 46
THREADS = 4

cases = YAML.load_file(Rails.root.join("script/regression/cases.yml"))
cases = cases.select { |c| ONLY.include?(c["word"]) } if ONLY.any?
if (set = ENV["SET"].presence)
  cases = set.start_with?("-") ? cases.reject { |c| c["set"] == set.delete_prefix("-") } : cases.select { |c| c["set"] == set }
end
BLIND = ENV["BLIND"] == "1"
REPEAT = ENV.fetch("REPEAT", "1").to_i.clamp(1, 5)
cases = cases.flat_map { |c| (1..REPEAT).map { |i| c.merge("run" => i) } }
calls = cases.size * MODELS.size
abort "#{calls} llamadas (~$#{(calls * 0.02).round(2)} con Sonnet; más con modelos caros): correr con CONFIRM=1 si Michael dio el OK." if calls > MAX_CALLS && ENV["CONFIRM"] != "1"
abort "Falta ANTHROPIC_API_KEY." if MODELS.any? { |m| m.start_with?("claude") } && AiDictionary.api_key.blank?
abort "Falta OPENAI_API_KEY." if MODELS.any? { |m| !m.start_with?("claude") } && OpenAiDictionary.api_key.blank?

def claude?(model) = model.start_with?("claude")

def lookup(model, spec)
  args = lookup_args(spec)
  if claude?(model)
    AiDictionary.lookup(**args) { |_head| } # con bloque va en streaming: meta trae head_seconds
  else
    name, effort = model.split("@").first.split(":")
    OpenAiDictionary.lookup(model: name, effort: effort, **args)
  end
end

# dólares de una llamada, con caché: Anthropic cobra la escritura a 1,25x y la lectura a 0,1x;
# OpenAI cuenta lo cacheado dentro de input_tokens y lo cobra a ~0,1x
def cost(model, usage)
  price_in, price_out = PRICES[model.split("@").first.split(":").first]
  return nil unless price_in

  usage = usage.to_h
  input = if usage.key?("cache_read_input_tokens") || usage.key?("cache_creation_input_tokens")
            usage["input_tokens"].to_i + usage["cache_creation_input_tokens"].to_i * 1.25 + usage["cache_read_input_tokens"].to_i * 0.1
          else
            cached = usage.dig("input_tokens_details", "cached_tokens").to_i
            usage["input_tokens"].to_i - cached + cached * 0.1
          end
  (input * price_in + usage["output_tokens"].to_i * price_out) / 1_000_000.0
end

word_key = ->(spec) { "#{spec['target']}|#{spec['word']}|#{spec['sentence']}" }
key = ->(spec) { "#{word_key.(spec)}|#{spec['run']}" }

# ok / unknown (dijo que no la reconoce) / wrong (respondió seguro, y mal)
def outcome(spec, data, problems)
  return "ok" if problems.empty?

  data["detected_case"] == "unrecognizable" && (spec["case"] || "target_language") != "unrecognizable" ? "unknown" : "wrong"
end

# tokens de razonamiento (ya incluidos en output_tokens y en el costo): prueba que el esfuerzo se aplicó
def reasoning_tokens(usage)
  usage = usage.to_h
  (usage.dig("output_tokens_details", "thinking_tokens") || usage.dig("output_tokens_details", "reasoning_tokens")).to_i
end

ICON = { "ok" => "✅", "unknown" => "🤷", "wrong" => "❌", "error" => "💥" }.freeze
# results[model][key] = { outcome:, problems:, gloss:, seconds:, head_seconds:, reasoning:, cost: }
results = MODELS.to_h do |model|
  # "modelo[:esfuerzo][@prompt]": @prompt = script/regression/prompts/<prompt>.txt en vez del
  # SYSTEM_PROMPT de la app (AiDictionary los lee en cada llamada, también OpenAiDictionary)
  base, prompt = model.split("@")
  ENV["AI_DICTIONARY_PROMPT_FILE"] = prompt && Rails.root.join("script/regression/prompts/#{prompt}.txt").to_s.tap do |f|
    abort "No existe #{f}" unless File.exist?(f)
  end
  if claude?(model)
    name, effort = base.split(":")
    ENV["AI_DICTIONARY_MODEL"] = name
    ENV["AI_DICTIONARY_EFFORT"] = effort
  end
  puts "\n== #{BLIND ? "grupo #{MODELS.index(model) + 1} de #{MODELS.size}" : model}"
  queue = Queue.new
  cases.each { |c| queue << c }
  rows = Concurrent::Hash.new
  Array.new(THREADS) do
    Thread.new do
      while (spec = (queue.pop(true) rescue nil))
        Rails.application.executor.wrap do
          result = lookup(model, spec)
          problems = check(spec, result.data, spec["word"])
          gloss = result.data["short_gloss"].to_h
          verdict = outcome(spec, result.data, problems)
          rows[key.(spec)] = { "outcome" => verdict, "problems" => problems, "seconds" => result.meta["seconds"],
                               "head_seconds" => result.meta["head_seconds"], "reasoning" => reasoning_tokens(result.meta["usage"]),
                               "cost" => cost(model, result.meta["usage"]), "data" => result.data,
                               "gloss" => [ gloss["disambiguator"], gloss["translation"] ].compact_blank.join(" · ") }
          puts BLIND ? "  · #{rows.size} de #{cases.size}" : "  #{ICON[verdict]} #{spec['word']} (#{result.meta['head_seconds']} / #{result.meta['seconds']} s)#{problems.empty? ? '' : " #{problems.join('; ')}"}"
        rescue StandardError => e
          rows[key.(spec)] = { "outcome" => "error", "problems" => [ "ERROR #{e.message.truncate(120)}" ], "gloss" => "" }
          puts "  💥 #{spec['word']}: #{e.message.truncate(120)}"
        end
      end
    end
  end.each(&:join)
  [ model, rows ]
end

def percentile(values, pct)
  sorted = values.compact.sort
  sorted.empty? ? nil : sorted[((sorted.size - 1) * pct).round]
end

pair = ->(values) { "#{percentile(values, 0.5) || '–'} / #{percentile(values, 0.9) || '–'}" }
summary = +"| Modelo | Bien | Inventa | No sabe | Error | Palabras bien #{(0..REPEAT).to_a.reverse.map { |n| "#{n}/#{REPEAT}" }.join(" · ")} | Cabeza s (mediana / p90) | Total s (mediana / p90) | Razonamiento (tokens, prom.) | $ por búsqueda | $ total |\n" \
                "|---|---|---|---|---|---|---|---|---|---|---|\n"
results.each do |model, rows|
  count = ->(o) { rows.values.count { |r| r["outcome"] == o } }
  by_word = cases.group_by { |c| word_key.(c) }.transform_values { |specs| specs.count { |c| rows[key.(c)]["outcome"] == "ok" } }
  consistency = if REPEAT > 1
                  REPEAT.downto(0).map { |n| by_word.values.count(n) }.join(" · ")
                else
                  "–"
                end
  costs = rows.values.map { |r| r["cost"] }.compact
  reasoning = rows.values.map { |r| r["reasoning"] }.compact
  summary << "| #{model} | #{count.("ok")} de #{rows.size} | #{count.("wrong")} | #{count.("unknown")} | #{count.("error")} | #{consistency} | " \
             "#{pair.(rows.values.map { |r| r["head_seconds"] })} | #{pair.(rows.values.map { |r| r["seconds"] })} | " \
             "#{reasoning.any? ? reasoning.sum / reasoning.size : '–'} | #{costs.any? ? format('%.4f', costs.sum / costs.size) : '?'} | " \
             "#{costs.any? ? format('%.3f', costs.sum) : '?'} |\n"
end

cell = lambda do |r|
  stats = r["seconds"] ? " · #{r['head_seconds'] || '–'}/#{r['seconds']} s · $#{format('%.4f', r['cost'] || 0)}" : ""
  "#{ICON[r['outcome']]} #{r['gloss']}#{r['problems'].empty? ? '' : " (#{r['problems'].join('; ')})"}#{stats}".gsub("|", "/")
end
detail = +"| Caso | #{MODELS.join(' | ')} |\n|---|#{'---|' * MODELS.size}\n"
cases.each do |spec|
  detail << "| #{spec['word']} (#{spec['target']})#{REPEAT > 1 ? " ##{spec['run']}" : ''} | #{MODELS.map { |m| cell.(results[m][key.(spec)]) }.join(' | ')} |\n"
end

# para revisar a mano: las palabras donde los modelos no sacan lo mismo (el chequeo automático solo
# mira el gloss; un humano decide quién tiene razón)
split = cases.group_by { |c| word_key.(c) }.select do |_, specs|
  MODELS.map { |m| specs.count { |c| results[m][key.(c)]["outcome"] == "ok" } }.uniq.size > 1
end
review = split.empty? ? "Ninguna: todos los modelos sacaron lo mismo en cada palabra.\n" : split.map do |_, specs|
  "- **#{specs.first['word']}** («#{specs.first['sentence']}»)\n" +
    MODELS.map { |m| "  - #{m}: #{specs.map { |c| cell.(results[m][key.(c)]) }.join(' / ')}" }.join("\n")
end.join("\n") + "\n"

out = "# Comparación — #{Time.now.strftime('%Y-%m-%d %H:%M')}\n\n" \
      "✅ bien · ❌ inventa (respondió seguro, y mal) · 🤷 no sabe (dijo que no la reconoce) · 💥 error. " \
      "Cabeza = lo primero que ve el usuario (streaming); total = la respuesta entera. En cada celda: cabeza/total en segundos y costo de esa llamada.\n\n" \
      "#{summary}\n## Para revisar a mano (los modelos no coinciden)\n\n#{review}\n## Detalle\n\n#{detail}"
# como los shakedowns: a coco-hq/scripts/shakedown-out/ (se sube con git y cualquier hilo lo lee;
# la conclusión va en su README). Sin coco-hq al lado, a tmp/regression/.
hq = Rails.root.join("../coco-hq/scripts/shakedown-out")
dir = hq.directory? ? hq.realpath : Rails.root.join("tmp/regression")
FileUtils.mkdir_p(dir)
stamp = "compare-#{Time.now.strftime('%Y%m%d-%H%M')}"
path = dir.join("#{stamp}#{'-clave' if BLIND}.md")
File.write(path, out)
File.write(path.sub_ext(".json"), JSON.pretty_generate(results)) # todo en crudo: segundos, costo, razonamiento y la respuesta entera

# las entradas enteras, palabra por palabra y modelo por modelo, para juzgar la calidad a mano
# (el chequeo automático solo mira lema, unidad, caso, registro y gloss)
entry = lambda do |d|
  return "  _(sin respuesta)_\n" unless d

  t = d.dig("meaning", "target_language_version").to_h
  n = d.dig("meaning", "native_language_version").to_h
  g = d["short_gloss"].to_h
  tags = [ d["frequency_level"] && "banda #{d['frequency_level']}", Array(d["register"]).join("/").presence,
           d["region"], d["understood_by"], t["commonality"] ].compact_blank.join(" · ")
  lines = [ "**#{d['lemma'] || d['analyzed_unit']}** (#{d['detected_case']}) — #{[ g['disambiguator'], g['translation'] ].compact_blank.join(' · ')}",
            tags.presence && "Etiquetas: #{tags}",
            d["brief_meaning"].presence && "Breve: #{d['brief_meaning']}",
            t["primary_meaning"].presence && "Significado: #{t['primary_meaning']}",
            n["primary_meaning"].presence && "En tu idioma: #{n['primary_meaning']}",
            t["contextual_meaning"].presence && "En esta oración: #{t['contextual_meaning']}",
            t["base_meaning"].presence && "Viene de: #{t['base_meaning']}#{t['base_connection'].present? ? " (#{t['base_connection']})" : ''}",
            t["usage_note"].presence && "Cómo se usa: #{t['usage_note']}",
            # todos: el primero puede ser del sentido correcto y los demás de otro
            *Array(t["example_sentences"]).map { |e| "Ejemplo: #{e.is_a?(Hash) ? e.values.compact.join(' — ') : e}" },
            Array(d["translation_options"]).empty? ? nil : "Opciones: #{d['translation_options'].map { |o| "#{o['target_phrase']} (#{o['fit']})" }.join(', ')}" ]
  lines.compact_blank.map { |l| "  - #{l}" }.join("\n") + "\n"
end
entries = +"# Entradas completas — #{Time.now.strftime('%Y-%m-%d %H:%M')}\n\nPrimera corrida de cada palabra. Todas las corridas, en el .json.\n"
cases.select { |c| c["run"] == 1 }.each do |spec|
  entries << "\n## #{spec['word']} (#{spec['target']}) «#{spec['sentence']}»\n\n"
  MODELS.each { |m| r = results[m][key.(spec)]; entries << "- #{ICON[r['outcome']]} **#{m}**\n#{entry.(r['data'])}" }
end
File.write(path.sub(".md", "-entradas.md"), entries)

# para juzgar a ciegas: cada caso con todas sus respuestas (modelos y repeticiones mezclados), los casos y las
# respuestas en orden al azar. La clave dice qué letra es de qué modelo y corrida.
if BLIND
  blind = +"# Revisión a ciegas — #{Time.now.strftime('%Y-%m-%d %H:%M')}\n\n" \
           "Cada caso trae todas sus respuestas en orden al azar. Notas por respuesta, antes de abrir la clave:\n\n" \
           "1. **Una idea**: seña, traducción, definición y ejemplos hablan de la misma, la de la oración.\n" \
           "2. **Significado, no costumbre**: la definición dice lo que siempre es cierto; lo frecuente va como tendencia o no va.\n" \
           "3. **Seña**: sola, en el frente de una carta, lleva a la palabra.\n" \
           "4. **Correcta y clara** para quien aprende.\n"
  answer_key = {}
  cases.group_by { |c| word_key.(c) }.values.shuffle.each.with_index(1) do |specs, number|
    spec = specs.first
    blind << "\n## #{number}. #{spec['word']} (#{spec['target']}) «#{spec['sentence']}»\n"
    answers = specs.flat_map { |c| MODELS.map { |m| [ m, c["run"], results[m][key.(c)]["data"] ] } }.shuffle
    answer_key[number] = answers.each_with_index.to_h do |(model, run, data), i|
      letter = ("A".."Z").to_a.fetch(i)
      blind << "\n### #{number}#{letter}\n\n#{entry.(data)}"
      [ letter, { "model" => model, "run" => run } ]
    end
  end
  File.write(dir.join("#{stamp}-ciega.md"), blind)
  File.write(dir.join("#{stamp}-clave-letras.json"), JSON.pretty_generate(answer_key))
  puts "\nPara juzgar: #{dir.join("#{stamp}-ciega.md")}\nNo abrir ni subir todavía: #{stamp}-clave*"
else
  puts "Entradas completas: #{path.sub('.md', '-entradas.md')}"
  puts "\n#{summary}\nDetalle: #{path}"
end
