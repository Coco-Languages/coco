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
# - "#nombre" al final prueba otro orden de generación (orders.rb; "#hoy" es el de la app):
#   MODELS=claude-sonnet-5-5#hoy,claude-sonnet-5-5#opciones. Se corren mezclados, y la tabla de tiempos dice cuándo
#   aparece lo primero útil. Con CASES=order van los casos de cases_order.yml; CASES=all, los dos archivos.
# - ESTIMATE=1 dice cuántas llamadas son y cuánto costarían, sin llamar. DRY_RUN=1 corre todo con respuestas
#   inventadas, gratis, para probar el script (los aciertos y los tiempos no significan nada).
# - BUDGET=1.05 es un tope duro en dólares (budget.rb): cada llamada aparta antes lo más que puede costar, contando
#   las que van en camino y los reintentos. Las que no caben salen como error "sin presupuesto". Como al final sobra
#   hasta lo de una llamada carísima (~$0.16 con Sonnet), el tope va un poco arriba de lo que dice ESTIMATE.
#   Duro solo con Claude: a los modelos de OpenAI no se les pone máximo de tokens, así que ahí es aproximado.
# - RESUME=<fecha-hora> toma las respuestas buenas de esa corrida y solo pide las que faltan (con los mismos
#   MODELS, casos y REPEAT). El gasto y el tope cuentan solo lo nuevo.
# - REPEAT=3 corre cada caso 3 veces (para ver si un acierto es suerte): la tabla dice cuántas
#   palabras salieron bien 3 de 3, 2 de 3, 1 de 3 y 0 de 3.
# - ONLY=fristalero,chamba corre solo esos casos; SET=dificiles o SET=sentidos, los marcados así en
#   cases.yml; SET=-sentidos, todos menos esos. SET=sentidos,idiomas junta varios. DIRECTION=meaning o
#   DIRECTION=options, solo «¿qué quiere decir?» o solo «¿cómo digo?».
# - BLIND=1, para juzgar la calidad a mano sin saber qué respuesta es de quién: la pantalla no dice cómo
#   va cada una y sale <fecha>-ciega.md con todas las respuestas (todas las repeticiones), en orden al azar y sin
#   modelo, prompt ni ✅/❌. Con CASES=confirm, cada respuesta sale como la pantalla de la app (learner_sheet.rb). Lo que lo revela lleva "clave" en el nombre: no se abre ni se sube a
#   coco-hq hasta que las notas estén escritas y subidas.
# - Cada fallo es "inventa" (respondió segura algo que no es) o "no sabe" (dijo que no la reconoce,
#   unrecognizable): lo segundo es honesto, lo primero es el error caro.
# - Cabeza = segundos hasta tener unidad, lema, gloss y banda (streaming, como la app); total = todo.
# - Precios por millón de tokens en PRICES; los de OpenAI salen de agregadores (nov 2026) y pueden
#   estar mal: PRICES_OVERRIDE="gpt-6.1-sol=2/10" los corrige.
# - Más de MAX_CALLS llamadas (~$1) pide CONFIRM=1: es un gasto que Michael aprueba.
# Salida: tabla en pantalla + coco-hq/scripts/shakedown-out/compare-<fecha>.md (+ -entradas.md y .json).
require "yaml"
require_relative "budget"
require_relative "checks"
require_relative "openai_dictionary"
require_relative "orders"
require_relative "learner_sheet"
Orders.install

PRICES = {
  # Anthropic (claude-api skill, 2026-11-03): entrada / salida
  "claude-haiku-5-5" => [0.10, 0.50], "claude-sonnet-5-5" => [2.0, 10.0],
  "claude-opus-5-5" => [4.0, 20.0], "claude-fable-5-2" => [8.0, 40.0],
  # OpenAI (agregadores, nov 2026: verificar en la página de precios de OpenAI)
  "gpt-6-astra" => [10.0, 50.0], "gpt-6.1-sol" => [2.0, 10.0], "gpt-6.1-terra" => [1.0, 5.0], "gpt-6-luna" => [0.10, 0.50]
}.merge(ENV["PRICES_OVERRIDE"].to_s.split(",").to_h { |pair| m, p = pair.split("="); [ m.strip, p.split("/").map(&:to_f) ] })

# leer de la caché, por entrada normal: 0,05x en Sonnet 5.5 y Opus 5.5; 0,025x en Fable 5.2; 0,1x en los demás
# (platform.claude.com/docs › Pricing, 25/12/2026). Antes se cobraba 0,1x a todos: el gasto de Sonnet salía de más
CACHE_READ = Hash.new(0.1).merge!("claude-sonnet-5-5" => 0.05, "claude-opus-5-5" => 0.05, "claude-fable-5-2" => 0.025).freeze

MODELS = ENV.fetch("MODELS", "claude-sonnet-5-5").split(",").map(&:strip)
ONLY = ENV["ONLY"].to_s.split(",").map(&:strip)
MAX_CALLS = 46
THREADS = 4
DRY = ENV["DRY_RUN"] == "1"
if DRY
  # sin clave la app contesta su respuesta enlatada y no pasa por el streaming; con esta sí, y no sale nada a la red
  ENV["ANTHROPIC_API_KEY"] = "de-mentira"
  abort "DRY_RUN es solo con modelos de Claude." unless MODELS.all? { |m| m.start_with?("claude") }
end

# "modelo[:esfuerzo][@prompt][#orden]"
def order_of(model) = model.split("#")[1]
def base_of(model) = model.split("#").first
MODELS.filter_map { |m| order_of(m) }.each { |name| Orders::ALL.key?(name) || abort("No existe el orden #{name}. Hay: #{Orders::ALL.keys.join(', ')}") }

files = { "all" => %w[cases cases_order], "order" => %w[cases_order], "confirm" => %w[cases_confirm] }.fetch(ENV.fetch("CASES", "cases"), %w[cases])
cases = files.flat_map { |f| YAML.load_file(Rails.root.join("script/regression/#{f}.yml")) }
cases = cases.select { |c| ONLY.include?(c["word"]) } if ONLY.any?
if (set = ENV["SET"].presence)
  names = set.delete_prefix("-").split(",")
  cases = cases.select { |c| names.include?(c["set"]) != set.start_with?("-") }
end
if (direction = ENV["DIRECTION"].presence)
  cases = cases.select { |c| (c["case"] == "native_language") == (direction == "options") }
end
BLIND = ENV["BLIND"] == "1"
REPEAT = ENV.fetch("REPEAT", "1").to_i.clamp(1, 5)
cases = cases.flat_map { |c| (1..REPEAT).map { |i| c.merge("run" => i) } }
calls = cases.size * MODELS.size
if ENV["ESTIMATE"] == "1"
  # medido el 25/12 con Sonnet 5.5, con la caché que hubo: 223 de significado y 16 de «¿cómo digo?»
  options = cases.count { |c| c["case"] == "native_language" } * MODELS.size
  puts "#{calls} llamadas: #{calls - options} de significado, #{options} de «¿cómo digo?» · ~$#{((calls - options) * 0.0089 + options * 0.0111).round(2)}"
  exit
end
abort "#{calls} llamadas (~$#{(calls * 0.02).round(2)} con Sonnet; más con modelos caros): correr con CONFIRM=1 si Michael dio el OK." if calls > MAX_CALLS && ENV["CONFIRM"] != "1" && !DRY
abort "Falta ANTHROPIC_API_KEY." if MODELS.any? { |m| m.start_with?("claude") } && AiDictionary.api_key.blank? && !DRY
abort "Falta OPENAI_API_KEY." if MODELS.any? { |m| !m.start_with?("claude") } && OpenAiDictionary.api_key.blank?

def claude?(model) = model.start_with?("claude")

def lookup(model, spec)
  args = lookup_args(spec)
  Thread.current[:dry_case] = spec["case"] if DRY
  if order_of(model) then Orders.lookup(order_of(model), **args) # [Result, tiempos]
  elsif claude?(model)
    AiDictionary.lookup(**args) { |_head| } # con bloque va en streaming: meta trae head_seconds
  else
    name, effort = model.split("@").first.split(":")
    OpenAiDictionary.lookup(model: name, effort: effort, **args)
  end
end

# dólares de una llamada, con caché: Anthropic cobra la escritura a 1,25x y la lectura según CACHE_READ;
# OpenAI cuenta lo cacheado dentro de input_tokens y lo cobra a ~0,1x
# warm: lo mismo si todo lo guardado se hubiera leído de la caché, para comparar versiones sin la suerte de cuál la escribió
def cost(model, usage, warm: false)
  name = base_of(model).split("@").first.split(":").first
  price_in, price_out = PRICES[name]
  return nil unless price_in

  usage = usage.to_h
  input = if usage.key?("cache_read_input_tokens") || usage.key?("cache_creation_input_tokens")
            read = CACHE_READ[name]
            usage["input_tokens"].to_i + usage["cache_creation_input_tokens"].to_i * (warm ? read : 1.25) + usage["cache_read_input_tokens"].to_i * read
          else
            cached = usage.dig("input_tokens_details", "cached_tokens").to_i
            usage["input_tokens"].to_i - cached + cached * 0.1
          end
  (input * price_in + usage["output_tokens"].to_i * price_out) / 1_000_000.0
end

# el nativo va en la clave: la misma palabra puede correr con dos
word_key = ->(spec) { "#{spec['target']}<#{spec['native']}|#{spec['word']}|#{spec['sentence']}" }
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
results = MODELS.to_h { |model| [ model, Concurrent::Hash.new ] }
BUDGET = ENV["BUDGET"]&.to_f
budget = Budget.new(BUDGET)
# lo más que puede costar un intento y una llamada (la app reintenta una vez si no contesta)
worst_attempt = MODELS.to_h do |model|
  price = PRICES[base_of(model).split("@").first.split(":").first]
  abort "BUDGET necesita el precio de #{model} (PRICES_OVERRIDE)." if BUDGET && !price
  # de sobra para el mensaje y lo que agregue un orden
  chars = AiDictionary::SYSTEM_PROMPT.size + AiDictionary::OUTPUT_SCHEMA.to_json.size + 6_000
  [ model, price ? Budget.worst_attempt(*price, input_chars: chars, max_tokens: AiDictionary::MAX_TOKENS) : 0.0 ]
end
if (stamp = ENV["RESUME"].presence)
  before = JSON.parse(File.read(Rails.root.join("../coco-hq/scripts/shakedown-out/compare-#{stamp}#{'-clave' if BLIND}.json")))
  keys = cases.map(&key)
  before.slice(*MODELS).each { |model, rows| rows.slice(*keys).each { |k, row| results[model][k] = row unless row["outcome"] == "error" } }
  puts "De #{stamp}: #{results.values.sum(&:size)} respuestas. Faltan #{MODELS.size * cases.size - results.values.sum(&:size)}."
end
# el modelo y el prompt van por ENV (AiDictionary los lee en cada llamada), así que cada grupo corre aparte;
# los órdenes de un mismo grupo van mezclados, para que la hora no favorezca a ninguno
MODELS.group_by { |m| base_of(m) }.each_with_index do |(name_and_prompt, group), index|
  # @prompt = script/regression/prompts/<prompt>.txt en vez del SYSTEM_PROMPT de la app
  base, prompt = name_and_prompt.split("@")
  ENV["AI_DICTIONARY_PROMPT_FILE"] = prompt && Rails.root.join("script/regression/prompts/#{prompt}.txt").to_s.tap do |f|
    abort "No existe #{f}" unless File.exist?(f)
  end
  if claude?(base)
    name, effort = base.split(":")
    ENV["AI_DICTIONARY_MODEL"] = name
    ENV["AI_DICTIONARY_EFFORT"] = effort
  end
  puts "\n== #{BLIND ? "grupo #{index + 1}" : group.join(', ')}"
  queue = Queue.new
  jobs = group.product(cases).reject { |model, spec| results[model][key.(spec)] }
  jobs.shuffle! if group.size > 1
  jobs.each { |job| queue << job }
  done = Concurrent::AtomicFixnum.new
  Array.new(THREADS) do
    Thread.new do
      while ((model, spec) = (queue.pop(true) rescue nil))
        most = worst_attempt[model] * 2
        unless budget.reserve(most)
          results[model][key.(spec)] = { "outcome" => "error", "problems" => [ "sin presupuesto" ], "gloss" => "" }
          next
        end
        charged = most # si algo falla y no se sabe cuánto costó, lo peor
        Rails.application.executor.wrap do
          result, times = lookup(model, spec)
          charged = cost(model, result.meta["usage"]).to_f
          charged += worst_attempt[model] if result.meta["seconds"].to_f >= AiDictionary::TIMEOUT # hubo un intento antes que no contestó
          # la forma copiada de la oración se oculta en la app (coco#112) y queda en meta: aquí cuenta
          data = result.meta["untranslated_form"] ? result.data.merge("form_translation" => result.meta["untranslated_form"]) : result.data
          problems = check(spec, data, spec["word"])
          problems += check_copied_form(spec, data) if order_of(model)
          problems += check_languages(spec, data) if order_of(model) && data["detected_case"] == "native_language" # check solo la hace en idioma meta
          gloss = data["short_gloss"].to_h
          verdict = outcome(spec, data, problems)
          results[model][key.(spec)] = { "outcome" => verdict, "problems" => problems, "seconds" => result.meta["seconds"],
                                         "head_seconds" => result.meta["head_seconds"], "times" => times,
                                         "reasoning" => reasoning_tokens(result.meta["usage"]),
                                         "cost" => cost(model, result.meta["usage"]), "warm_cost" => cost(model, result.meta["usage"], warm: true), "usage" => result.meta["usage"], "data" => data, "shown" => result.data,
                                         "gloss" => [ gloss["disambiguator"], gloss["translation"] ].compact_blank.join(" · ") }
          puts BLIND ? "  · #{done.increment} de #{jobs.size}" : "  #{ICON[verdict]} #{spec['word']}#{" [#{order_of(model)}]" if order_of(model)} (#{result.meta['head_seconds']} / #{result.meta['seconds']} s)#{problems.empty? ? '' : " #{problems.join('; ')}"}"
        rescue StandardError => e
          charged = Budget.failed_cost(e.message, most) if charged == most
          results[model][key.(spec)] = { "outcome" => "error", "problems" => [ "ERROR #{e.message.truncate(120)}" ], "gloss" => "" }
          puts "  💥 #{spec['word']}: #{e.message.truncate(120)}"
        ensure
          budget.settle(most, charged)
        end
      end
    end
  end.each(&:join)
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

# lo que se ve y cuándo, aparte por dirección: segundos, mediana / p90
if results.values.any? { |rows| rows.values.any? { |r| r["times"] } }
  summary << "\n| Orden | Dirección | Primero útil | Aviso (registro y región) | Seña completa | Todo | Llegó sin aviso | Esperó a todas |\n|---|---|---|---|---|---|---|---|\n"
  results.each do |model, rows|
    { "¿qué quiere decir?" => false, "¿cómo digo?" => true }.each do |label, native|
      seen = cases.filter_map { |c| rows[key.(c)] if (c["case"] == "native_language") == native }.select { |r| r["times"] }
      next if seen.empty?

      time = ->(k) { pair.(seen.map { |r| r["times"][k] }) }
      late = seen.count { |r| r["times"]["warning"] > r["times"]["first"] }
      summary << "| #{order_of(model)} | #{label} | #{time.('first')} | #{time.('warning')} | #{native ? '–' : time.('gloss')} | #{pair.(seen.map { |r| r['seconds'] })} | #{late} de #{seen.size} | #{native ? seen.count { |r| r['times']['waited'] } : '–'} |\n"
    end
  end
  # por tema: si algo mejora solo en uno, no es una mejora general
  kinds = cases.group_by { |c| c["kind"] || c["set"] || "de siempre" }
  summary << "\n| Tema | #{MODELS.join(' | ')} |\n|---|#{'---|' * MODELS.size}\n"
  kinds.each { |kind, specs| summary << "| #{kind} | #{MODELS.map { |m| "#{specs.count { |c| results[m][key.(c)]['outcome'] == 'ok' }} de #{specs.size}" }.join(' | ')} |\n" }
end

# Consistencia: la acepción se guarda y se reusa, así que una respuesta que cambia de una vez a otra importa
# aunque el promedio sea bueno. "Mismo lema" = la entrada sería la misma, acierte o no
if REPEAT > 1
  groups = cases.group_by { |c| word_key.(c) }.values
  steps = REPEAT.downto(0).to_a
  summary << "\n**Consistencia:** de #{REPEAT} respuestas al mismo caso, cuántas están bien. Un error de la API cuenta como mal.\n\n" \
             "| Tema | Modelo | #{steps.map { |n| "#{n}/#{REPEAT}" }.join(' | ')} | Mismo lema las #{REPEAT} |\n|---|---|#{'---|' * (steps.size + 1)}\n"
  topics = { "TODOS" => groups }.merge(groups.group_by { |specs| specs.first["kind"] || specs.first["set"] || "de siempre" })
  topics.each do |topic, words|
    MODELS.each do |m|
      right = words.map { |specs| specs.count { |c| results[m][key.(c)]["outcome"] == "ok" } }
      meaning = words.reject { |specs| specs.first["case"] == "native_language" }
      same = meaning.count { |specs| specs.all? { |c| results[m][key.(c)]["data"] } && specs.map { |c| results[m][key.(c)]["data"]["lemma"].to_s.downcase }.uniq.one? }
      summary << "| #{topic} | #{m} | #{steps.map { |n| right.count(n) }.join(' | ')} | #{meaning.any? ? "#{same} de #{meaning.size}" : '–'} |\n"
    end
  end
end
if (ambiguous = cases.select { |c| c["senses"] }).any?
  summary << "\n**Oraciones ambiguas:** a qué lectura se fue cada respuesta.\n\n| Oración | #{MODELS.join(' | ')} |\n|---|#{'---|' * MODELS.size}\n"
  ambiguous.group_by { |c| word_key.(c) }.each_value do |specs|
    read = MODELS.map do |m|
      specs.map { |c| (data = results[m][key.(c)]["data"]) ? senses_in(c, data).join("+").presence || "otra" : "error" }.tally.map { |name, n| "#{name} #{n}" }.join(", ")
    end
    summary << "| #{specs.first['sentence']} (#{specs.first['word']}) | #{read.join(' | ')} |\n"
  end
end

cell = lambda do |r|
  stats = r["seconds"] ? " · #{r['head_seconds'] || '–'}/#{r['seconds']} s · $#{format('%.4f', r['cost'] || 0)}" : ""
  "#{ICON[r['outcome']]} #{r['gloss']}#{r['problems'].empty? ? '' : " (#{r['problems'].join('; ')})"}#{stats}".gsub("|", "/")
end
detail = +"| Caso | #{MODELS.join(' | ')} |\n|---|#{'---|' * MODELS.size}\n"
cases.each do |spec|
  detail << "| #{spec['word']} (#{spec['target']}<#{spec['native']})#{REPEAT > 1 ? " ##{spec['run']}" : ''} | #{MODELS.map { |m| cell.(results[m][key.(spec)]) }.join(' | ')} |\n"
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
dir = hq.directory? && !DRY ? hq.realpath : Rails.root.join(DRY ? "tmp/regression-dry" : "tmp/regression")
FileUtils.mkdir_p(dir)
stamp = "compare-#{Time.now.strftime('%Y%m%d-%H%M')}"
path = dir.join("#{stamp}#{'-clave' if BLIND}.md")
File.write(path, out)
File.write(path.sub_ext(".json"), JSON.pretty_generate(results)) # todo en crudo: segundos, costo, razonamiento y la respuesta entera

# las entradas enteras, palabra por palabra y modelo por modelo, para juzgar la calidad a mano
# (el chequeo automático solo mira lema, unidad, caso, registro y gloss)
entry = lambda do |d, searched = nil|
  return "  _(sin respuesta)_\n" unless d

  t = d.dig("meaning", "target_language_version").to_h
  n = d.dig("meaning", "native_language_version").to_h
  g = d["short_gloss"].to_h
  tags = [ d["frequency_level"] && "banda #{d['frequency_level']}", Array(d["register"]).join("/").presence,
           d["region"], d["understood_by"], t["commonality"] ].compact_blank.join(" · ")
  term = d["lemma"] || d["analyzed_unit"] || searched
  # la misma regla que la pantalla (TermSummary.seen): la forma entre paréntesis, o la frase en su línea
  seen = d["detected_case"] == "target_language" ? TermSummary.seen(d, searched.to_s, term.to_s) : {}
  form = [ seen["form"], seen["form_translation"] ].compact_blank.join(" · ")
  lines = [ "**#{term}**#{" (#{form})" if form.present?} (#{d['detected_case']}) — #{[ g['disambiguator'], g['translation'] ].compact_blank.join(' · ')}",
            seen["here"] && "**Tu frase:** #{[ seen['here']['text'], seen['here']['translation'] ].compact_blank.join(' → ')}",
            d["detected_case"] != "native_language" && tags.presence && "Etiquetas: #{tags}",
            d["brief_meaning"].presence && "Breve: #{d['brief_meaning']}",
            t["primary_meaning"].presence && "Significado: #{t['primary_meaning']}",
            n["primary_meaning"].presence && "En tu idioma: #{n['primary_meaning']}",
            t["contextual_meaning"].presence && "En esta oración: #{t['contextual_meaning']}",
            n["contextual_meaning"].presence && "En esta oración (tu idioma): #{n['contextual_meaning']}",
            t["base_meaning"].presence && "Viene de: #{t['base_meaning']}#{t['base_connection'].present? ? " (#{t['base_connection']})" : ''}",
            n["base_meaning"].presence && "Viene de (tu idioma): #{n['base_meaning']}#{n['base_connection'].present? ? " (#{n['base_connection']})" : ''}",
            # todos: el primero puede ser del sentido correcto y los demás de otro
            *Array(t["example_sentences"]).map { |e| "Ejemplo: #{e.is_a?(Hash) ? e.values.compact.join(' — ') : e}" },
            # cada opción como su fila: aviso, banda, registros, región, tu oración y las notas
            *Array(d["translation_options"]).flat_map do |o|
              chips = [ ("⚠️ puede malinterpretarse" if o["fit"] == "loose"), "banda #{o['frequency_level']}", (Array(o["registers"]) - %w[neutral]).join("/"), o["region"] ]
              [ "Opción: **#{o['target_phrase']}** — #{o['native_translation']} · #{chips.compact_blank.join(' · ')}",
                *[ o["sentence_in_target"], o["usage_note_target_lang"], o["usage_note_native_lang"] ].compact_blank.map { |line| "  #{line}" } ]
            end ]
  lines.select(&:present?).map { |l| "  - #{l}" }.join("\n") + "\n"
end
entries = +"# Entradas completas — #{Time.now.strftime('%Y-%m-%d %H:%M')}\n\nPrimera corrida de cada palabra. Todas las corridas, en el .json.\n"
cases.select { |c| c["run"] == 1 }.each do |spec|
  entries << "\n## #{spec['word']} (#{spec['target']}) «#{spec['sentence']}»\n\n"
  MODELS.each { |m| r = results[m][key.(spec)]; entries << "- #{ICON[r['outcome']]} **#{m}**\n#{entry.(r['shown'], spec['word'])}" }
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
           "4. **Correcta y clara** para quien aprende.\n" \
           "5. **Tu frase**: la traducción de lo que tocaste está en su idioma y dice lo que pasa en esa oración.\n" \
           "6. **Avisos**: lo vulgar, ofensivo o regional está marcado, y lo que no lo es, no.\n" \
           "7. **Opciones** («¿cómo digo?»): la primera es la que diría un nativo; no falta ni sobra ninguna. Su traducción " \
           "va en el idioma del que aprende y dice lo que la opción significa sola, fuera de contexto («puta — whore» está bien: lo pide el prompt). " \
           "Anotar el tipo de error: idioma, región, registro, primera, otra.\n" \
           "8. **Ambiguas**: si la oración admite otra lectura, vale cualquiera, sin mezclarlas ni inventar un contexto que no está.\n" \
           "9. **Acepción**: un número por idea dentro del caso (1, 2...). El mismo número en todas las de una versión = se guardaría siempre la misma acepción. El lema solo no lo dice: «banco» puede ser dos.\n" \
           "10. **Quién siente**: en «me gusta», «tu me manques» o «mir gefällt», el sujeto no es quien siente. Si la seña, la traducción o la definición ponen al revés quién hace qué, anotar «sentido: al revés», leyendo lo que dice. Que la definición use la palabra es otro defecto y se anota aparte.\n" \
           "11. **Todos los defectos**: un campo en otro idioma también se lee; si además dice algo mal, se anotan los dos.\n"
  answer_key = {}
  cases.group_by { |c| word_key.(c) }.values.shuffle.each.with_index(1) do |specs, number|
    spec = specs.first
    blind << "\n## #{number}. #{spec['word']} (#{spec['target']}, nativo #{spec['native']}) «#{spec['sentence']}»\n"
    # con más de 26 respuestas las letras siguen: AA, AB...
    answers = specs.flat_map { |c| MODELS.map { |m| [ m, c["run"], results[m][key.(c)]["shown"] ] } }.shuffle
    answer_key[number] = answers.each_with_index.to_h do |(model, run, data), i|
      letter = ("A".."ZZ").first(i + 1).last
      sheet = ENV["CASES"] == "confirm" && data ? "#{LearnerSheet.text(data, spec)}\n" : entry.(data, spec["word"])
      blind << "\n### #{number}#{letter}\n\n#{sheet}"
      # la huella del texto ata la nota a su versión: si las letras o el orden se cruzan, no calza
      [ letter, { "model" => model, "run" => run, "sha" => Digest::SHA256.hexdigest(sheet.strip) } ]
    end
  end
  File.write(dir.join("#{stamp}-ciega.md"), blind)
  File.write(dir.join("#{stamp}-clave-letras.json"), JSON.pretty_generate(answer_key))
  puts "\nGasto: $#{budget.spent.round(3)}"
  puts "\nPara juzgar: #{dir.join("#{stamp}-ciega.md")}\nNo abrir ni subir todavía: #{stamp}-clave*"
else
  puts "Entradas completas: #{path.sub('.md', '-entradas.md')}"
  puts "\n#{summary}\nDetalle: #{path}"
end
