# bin/compare: los mismos casos de cases.yml contra varios modelos (Claude, OpenAI y Gemini), con el mismo
# prompt y schema, para comparar acierto, segundos y costo. No escribe en la base ni toca last.json.
#
#   MODELS=claude-sonnet-5-5,gpt-6.1-sol,gpt-6.1-sol:low bin/compare
#
# - Un modelo que empieza con "claude" va por AiDictionary.lookup tal cual corre en la app (sin
#   thinking); "claude-sonnet-5-5:low" lo hace pensar a ese esfuerzo (low, medium, high).
#   Uno que empieza con "gemini" va por GeminiDictionary (GEMINI_API_KEY; ":medium" = thinkingLevel).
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
# - Cada fallo tiene su tipo (failure_kind): ❌ significado (posible invento: se confirma leyendo), 🔶 análisis
#   (entendió, pero otra unidad, lema o caso), ✏️ redacción (seña, palabra en la definición, idioma) y 🤷 no sabe
#   (dijo que no la reconoce: honesto). Un chequeo que falla no es siempre un invento.
# - Primero útil = lo primero que sirve al usuario: la cabeza, o en «¿cómo digo?» la primera opción que encaja.
# - BUDGET=15 deja de llamar si el gasto medido pasa de $15. Cada fila del .json guarda la respuesta entera y su
#   meta (modelo, stop_reason, tokens, segundos).
# - Cabeza = segundos hasta tener unidad, lema, gloss y banda (streaming, como la app); total = todo.
# - Precios por millón de tokens en PRICES (entrada/salida/lectura de caché/escritura de caché);
#   PRICES_OVERRIDE="gpt-6.1-sol=2/10/0.2/2" los corrige.
# - Un caso `known` de cases.yml que falla por lo conocido cuenta como limitación conocida, no como fallo
#   nuevo. La clave lista cada fallo con la oración, lo esperado y lo que salió.
# - Más de MAX_CALLS llamadas (~$1) pide CONFIRM=1: es un gasto que Michael aprueba.
# Salida: tabla en pantalla + coco-hq/scripts/shakedown-out/compare-<fecha>.md (+ -entradas.md y .json).
require "yaml"
require_relative "checks"
require_relative "openai_dictionary"
require_relative "gemini_dictionary"

# Dólares por millón de tokens: entrada, salida, lectura de caché, escritura de caché. Verificado el 30/12/2026:
# Anthropic en la skill claude-api (Sonnet 5.5/5.6 y Opus 5.5/5.6 leen la caché a 0,05x, no 0,1x; escritura 1,25x);
# gpt-6.2-sol en developers.openai.com/api/docs/models/gpt-6.2-sol (hasta 272k de entrada). El razonamiento
# se cobra como salida en los dos. Los gpt-6.1/6 son de noviembre (agregadores): lectura 0,1x supuesta.
PRICES = {
  "claude-haiku-5-5" => [0.10, 0.50, 0.01, 0.125], "claude-sonnet-5-5" => [2.0, 10.0, 0.10, 2.50],
  "claude-sonnet-5-6" => [2.0, 10.0, 0.10, 2.50], "claude-opus-5-5" => [4.0, 20.0, 0.20, 5.0],
  "claude-opus-5-6" => [4.0, 20.0, 0.20, 5.0], "claude-fable-5-2" => [8.0, 40.0, 0.20, 10.0],
  "gpt-6.2-sol" => [2.0, 10.0, 0.10, 2.50],
  # aistudio.google.com/docs/pricing, 31/12/2026: caché implícita a $0,075 (95% menos), sin escritura que cobrar
  "gemini-helium" => [1.50, 7.50, 0.075, 0.0],
  "gpt-6-astra" => [10.0, 50.0, 1.0, 10.0], "gpt-6.1-sol" => [2.0, 10.0, 0.20, 2.0], "gpt-6.1-terra" => [1.0, 5.0, 0.10, 1.0],
  "gpt-6-luna" => [0.10, 0.50, 0.01, 0.10]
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
def claude?(model) = model.start_with?("claude")
def gemini?(model) = model.start_with?("gemini")

abort "Falta OPENAI_API_KEY." if MODELS.any? { |m| !claude?(m) && !gemini?(m) } && OpenAiDictionary.api_key.blank?
abort "Falta GEMINI_API_KEY." if MODELS.any? { |m| gemini?(m) } && GeminiDictionary.api_key.blank?

def lookup(model, spec)
  args = lookup_args(spec)
  if claude?(model)
    AiDictionary.lookup(**args) { |_head| } # con bloque va en streaming: meta trae head_seconds
  else
    name, effort = model.split("@").first.split(":")
    (gemini?(model) ? GeminiDictionary : OpenAiDictionary).lookup(model: name, effort: effort, **args)
  end
end

# Tokens de una llamada con la misma forma para los tres: input = todo lo que entró (con lo cacheado),
# read/write = caché, output = todo lo cobrado como salida (con el razonamiento), reasoning = la parte pensada.
# Anthropic: input_tokens es solo lo que no estaba en caché. OpenAI: input_tokens y output_tokens ya lo
# incluyen todo. Gemini (usageMetadata): promptTokenCount incluye la caché; el pensamiento va aparte de
# candidatesTokenCount y se cobra igual.
def tokens(usage)
  u = usage.to_h
  if u.key?("promptTokenCount")
    { "input" => u["promptTokenCount"].to_i, "read" => u["cachedContentTokenCount"].to_i, "write" => 0,
      "output" => u["candidatesTokenCount"].to_i + u["thoughtsTokenCount"].to_i, "reasoning" => u["thoughtsTokenCount"].to_i }
  elsif u.key?("cache_read_input_tokens") || u.key?("cache_creation_input_tokens")
    { "input" => u["input_tokens"].to_i + u["cache_read_input_tokens"].to_i + u["cache_creation_input_tokens"].to_i,
      "read" => u["cache_read_input_tokens"].to_i, "write" => u["cache_creation_input_tokens"].to_i,
      "output" => u["output_tokens"].to_i, "reasoning" => u.dig("output_tokens_details", "thinking_tokens").to_i }
  else
    { "input" => u["input_tokens"].to_i, "read" => u.dig("input_tokens_details", "cached_tokens").to_i,
      "write" => u.dig("input_tokens_details", "cache_write_tokens").to_i,
      "output" => u["output_tokens"].to_i, "reasoning" => u.dig("output_tokens_details", "reasoning_tokens").to_i }
  end
end

# dólares de una llamada, con los tokens de tokens(): lo no cacheado a precio de entrada, la caché a su precio
def cost(model, usage)
  price_in, price_out, price_read, price_write = PRICES[model.split("@").first.split(":").first]
  return nil unless price_in && usage

  t = tokens(usage)
  ((t["input"] - t["read"] - t["write"]) * price_in + t["read"] * (price_read || price_in * 0.1) +
    t["write"] * (price_write || price_in * 1.25) + t["output"] * price_out) / 1_000_000.0
end

word_key = ->(spec) { "#{spec['target']}|#{spec['word']}|#{spec['sentence']}" }
key = ->(spec) { "#{word_key.(spec)}|#{spec['run']}" }

# Qué tipo de fallo: un chequeo de Ruby que falla no es siempre un invento (Michael, 2026-12-30). Una definición
# correcta con otra unidad analizada no es lo mismo que inventar qué quiere decir «fristalero». De peor a menos grave:
#   meaning   el significado no es el esperado (gloss, idea que falta, otro sentido, opciones que no encajan):
#             posible invento, se confirma leyendo
#   analysis  entendió, pero analizó otra cosa (lema, unidad, forma vista, caso, registro, opciones que faltan)
#   wording   cómo lo escribió (la seña, la definición que delata la palabra, otro idioma, nota de uso de más)
#   unknown   dijo que no la reconoce (honesto: no es un invento)
FAILURE_KINDS = {
  "meaning" => [ /\Agloss /, /\Aa la definición le falta la idea/, /\Ala definición trae/, /\Aejemplos de otro sentido/,
                 /\Aopciones /, /\Aprimera opción/, /\Ano encaja/ ],
  "analysis" => [ /\Alema /, /\Aunidad /, /\Aforma vista/, /\Acaso /, /\Aregistro /, /\Atrae opciones/, /\Atrae significado/,
                  /\Atrae seña/, /\Asin opciones/, /\Aopción sin/ ],
  "wording" => [ /\Ala seña trae/, /\Ala definición usa/, /\Aidioma:/, /nota de uso/ ]
}.freeze

def failure_kind(problem)
  FAILURE_KINDS.find { |_, patterns| patterns.any? { |re| problem.match?(re) } }&.first || "meaning"
end

def outcome(spec, data, problems)
  return "ok" if problems.empty?
  return "unknown" if data["detected_case"] == "unrecognizable" && (spec["case"] || "target_language") != "unrecognizable"

  kinds = problems.map { |problem| failure_kind(problem) }
  %w[meaning analysis wording].find { |kind| kinds.include?(kind) }
end

# Lo primero útil: en «¿cómo digo?», la primera opción que encaja del todo; si no, la cabeza (palabra y gloss)
def first_useful(meta)
  meta["first_option_seconds"] || meta["head_seconds"]
end

# ¿el caso falló solo por su limitación conocida (known / known_if en cases.yml)? Como en run.rb
def known_failure?(spec, problems)
  spec["known"].present? && problems.any? && problems.all? { |p| !p.start_with?("ERROR") && p.match?(spec["known_if"].to_s) }
end

# Lo que el caso espera y lo que salió, para leer un fallo sin abrir cases.yml
EXPECTED_FIELDS = { "case" => "caso", "lemma" => "lema", "unit" => "unidad", "form" => "forma vista", "register" => "registro",
                    "gloss" => "gloss", "options" => "opciones", "first" => "primera opción" }.freeze
def expected_summary(spec)
  EXPECTED_FIELDS.filter_map { |field, label| spec[field] && "#{label}: #{Array(spec[field]).join(' | ')}" }.join(" · ").presence ||
    "solo los chequeos generales (una idea, sin la palabra, idiomas)"
end

def actual_summary(data)
  g = data["short_gloss"].to_h
  [ "caso: #{data['detected_case']}", "lema: #{data['lemma']}", "unidad: #{data['analyzed_unit']}",
    "gloss: #{[ g['disambiguator'], g['translation'] ].compact_blank.join(' · ')}",
    data["form_translation"].present? && "forma vista: #{data['form_translation']}",
    Array(data["translation_options"]).first && "primera opción: #{data['translation_options'].first['target_phrase']}" ].compact_blank.join(" · ")
end

# ¿trae nota «Cómo se usa»? (solo sentidos: «¿cómo digo?» no tiene)
def usage_note?(data)
  data.dig("meaning", "target_language_version", "usage_note").present?
end

ICON = { "ok" => "✅", "meaning" => "❌", "analysis" => "🔶", "wording" => "✏️", "unknown" => "🤷", "error" => "💥", "skipped" => "⏭️" }.freeze
# BUDGET=15: si el gasto medido de la corrida pasa de $15, las llamadas que faltan no se hacen (⏭️)
BUDGET = ENV["BUDGET"].presence&.to_f
spent = Concurrent::AtomicReference.new(0.0)
run = { "started_at" => Time.now.iso8601, "commit" => git_version, "app_prompt" => AiDictionary::PROMPT_FINGERPRINT,
        "models" => MODELS, "cases" => cases.size, "repeat" => REPEAT, "blind" => BLIND, "budget" => BUDGET,
        "prices" => MODELS.to_h { |m| [ m, PRICES[m.split("@").first.split(":").first] ] }, "prompts" => {} }
# results[model][key] = { outcome:, known:, problems:, gloss:, seconds:, head_seconds:, reasoning:, cost:, data:, meta: }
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
  # la huella del prompt que de verdad se mandó (con @prompt, el del archivo)
  run["prompts"][model] = Digest::SHA256.hexdigest(AiDictionary.system_prompt + AiDictionary::OUTPUT_SCHEMA.to_json)[0, 12]
  puts "\n== #{BLIND ? "grupo #{MODELS.index(model) + 1} de #{MODELS.size}" : model}"
  queue = Queue.new
  cases.each { |c| queue << c }
  rows = Concurrent::Hash.new
  Array.new(THREADS) do
    Thread.new do
      while (spec = (queue.pop(true) rescue nil))
        Rails.application.executor.wrap do
          if BUDGET && spent.get > BUDGET
            rows[key.(spec)] = { "outcome" => "skipped", "problems" => [ "sin hacer: se pasó BUDGET=#{BUDGET}" ], "gloss" => "" }
            next
          end
          result = lookup(model, spec)
          problems = check(spec, result.data, spec["word"])
          gloss = result.data["short_gloss"].to_h
          verdict = outcome(spec, result.data, problems)
          dollars = cost(model, result.meta["usage"])
          spent.update { |total| total + dollars.to_f }
          name, effort = base.split(":")
          rows[key.(spec)] = { "outcome" => verdict, "known" => known_failure?(spec, problems), "problems" => problems,
                               "config" => { "model" => name, "effort" => effort, "sent_to" => result.meta["model"] },
                               "tokens" => tokens(result.meta["usage"]), "seconds" => result.meta["seconds"],
                               "head_seconds" => result.meta["head_seconds"], "first_useful_seconds" => first_useful(result.meta),
                               "reasoning" => tokens(result.meta["usage"])["reasoning"],
                               "cost" => dollars, "data" => result.data, "meta" => result.meta,
                               "gloss" => [ gloss["disambiguator"], gloss["translation"] ].compact_blank.join(" · ") }
          puts BLIND ? "  · #{rows.size} de #{cases.size}" : "  #{ICON[verdict]} #{spec['word']} (#{first_useful(result.meta)} / #{result.meta['seconds']} s)#{problems.empty? ? '' : " #{problems.join('; ')}"}"
        rescue StandardError => e
          rows[key.(spec)] = { "outcome" => "error", "problems" => [ "ERROR #{e.message.truncate(300)}" ], "gloss" => "" }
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
avg = ->(values) { values.compact.any? ? (values.compact.sum.to_f / values.compact.size).round : "–" }
summary = +"| Modelo | Bien | Limitación conocida | Fallos nuevos ❌ / 🔶 / ✏️ / 🤷 | Errores (cortadas) |" \
           "#{" Palabras bien #{(0..REPEAT).to_a.reverse.map { |n| "#{n}/#{REPEAT}" }.join(' · ')} |" if REPEAT > 1}" \
           " Primero útil s (mediana / p90) | Total s (mediana / p90) | Entrada (tokens, prom.; % de caché) | Salida (tokens, prom.) |" \
           " Razonamiento (tokens, prom.; respuestas con razonamiento) | Notas de uso | $ por búsqueda | $ total |\n" \
           "|---|---|---|---|---|#{'---|' if REPEAT > 1}---|---|---|---|---|---|---|---|\n"
results.each do |model, rows|
  all = rows.values
  done = all.select { |r| r["tokens"] }
  fresh = ->(kind) { all.count { |r| r["outcome"] == kind && !r["known"] } }
  errors = all.select { |r| %w[error skipped].include?(r["outcome"]) }
  cut = errors.count { |r| r["problems"].join.match?(/incompleta|max_tokens|MAX_TOKENS|schema_enforcement/) }
  by_word = cases.group_by { |c| word_key.(c) }.transform_values { |specs| specs.count { |c| rows[key.(c)]["outcome"] == "ok" } }
  costs = all.map { |r| r["cost"] }.compact
  input = done.sum { |r| r["tokens"]["input"] }
  read = done.sum { |r| r["tokens"]["read"] }
  senses = all.select { |r| r["data"] && r["data"]["detected_case"] != "native_language" }
  summary << "| #{model} | #{all.count { |r| r['outcome'] == 'ok' }} de #{all.size} | #{all.count { |r| r['known'] }} | " \
             "#{%w[meaning analysis wording unknown].map(&fresh).join(' / ')} | #{errors.size} (#{cut}) |" \
             "#{" #{REPEAT.downto(0).map { |n| by_word.values.count(n) }.join(' · ')} |" if REPEAT > 1}" \
             " #{pair.(all.map { |r| r["first_useful_seconds"] })} | #{pair.(all.map { |r| r["seconds"] })} | " \
             "#{avg.(done.map { |r| r['tokens']['input'] })}; #{input.positive? ? (100.0 * read / input).round : '–'}% | " \
             "#{avg.(done.map { |r| r['tokens']['output'] })} | " \
             "#{avg.(done.map { |r| r['tokens']['reasoning'] })}; #{done.count { |r| r['tokens']['reasoning'].positive? }} de #{done.size} | " \
             "#{senses.count { |r| usage_note?(r['data']) }} de #{senses.size} | " \
             "#{costs.any? ? format('%.4f', costs.sum / costs.size) : '?'} | #{costs.any? ? format('%.3f', costs.sum) : '?'} |\n"
end

# Cada fallo con la oración, lo esperado y lo que salió; los conocidos aparte, y los errores de API con su mensaje
failures = +""
results.each do |model, rows|
  bad = cases.filter_map { |c| (r = rows[key.(c)])["outcome"] == "ok" ? nil : [ c, r ] }
  next if bad.empty?

  failures << "\n### #{model}\n\n"
  bad.sort_by { |_, r| [ r["known"] ? 1 : 0, %w[error meaning analysis wording unknown skipped].index(r["outcome"]).to_i ] }.each do |spec, r|
    failures << "- #{ICON[r['outcome']]} #{'(conocida) ' if r['known']}**#{spec['word']}** («#{spec['sentence']}»)\n"
    failures << "  - Se espera: #{expected_summary(spec)}#{" · limitación conocida: #{spec['known']}" if spec['known']}\n"
    failures << "  - Salió: #{actual_summary(r['data'])}\n" if r["data"]
    failures << "  - Problemas: #{r['problems'].join('; ')}\n"
  end
end

cell = lambda do |r|
  stats = r["seconds"] ? " · #{r['first_useful_seconds'] || '–'}/#{r['seconds']} s · $#{format('%.4f', r['cost'] || 0)}" : ""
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
      "✅ bien · ❌ significado (posible invento: confirmar leyendo) · 🔶 análisis (otra unidad, lema o caso) · ✏️ redacción (seña, palabra en la definición, idioma) · " \
      "🤷 no sabe (dijo que no la reconoce) · 💥 error · ⏭️ sin hacer (BUDGET). " \
      "Primero útil = la cabeza, o la primera opción que encaja en «¿cómo digo?» (streaming); total = la respuesta entera. En cada celda: primero útil/total en segundos y costo de esa llamada.\n\n" \
      "Corrida: commit #{run['commit']} · prompt #{run['prompts'].values.uniq.join(', ')} (app #{run['app_prompt']}) · " \
      "#{cases.size} casos × #{MODELS.size} modelos\n\n" \
      "#{summary}\n## Fallos (oración, lo esperado, lo que salió)\n#{failures.presence || "\nNinguno.\n"}\n" \
      "## Para revisar a mano (los modelos no coinciden)\n\n#{review}\n## Detalle\n\n#{detail}"
# como los shakedowns: a coco-hq/scripts/shakedown-out/ (se sube con git y cualquier hilo lo lee;
# la conclusión va en su README). Sin coco-hq al lado, a tmp/regression/.
hq = Rails.root.join("../coco-hq/scripts/shakedown-out")
dir = hq.directory? ? hq.realpath : Rails.root.join("tmp/regression")
FileUtils.mkdir_p(dir)
stamp = "compare-#{Time.now.strftime('%Y%m%d-%H%M')}"
path = dir.join("#{stamp}#{'-clave' if BLIND}.md")
File.write(path, out)
# todo en crudo: la corrida (commit, huellas del prompt, precios) y por modelo y caso la respuesta entera, su meta,
# tokens, segundos, costo y configuración
File.write(path.sub_ext(".json"), JSON.pretty_generate({ "run" => run.merge("finished_at" => Time.now.iso8601), "results" => results }))

# las entradas enteras, palabra por palabra y modelo por modelo, para juzgar la calidad a mano
# (el chequeo automático solo mira lema, unidad, caso, registro y gloss): entry_markdown, en checks.rb
entry = method(:entry_markdown)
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
           "Cada caso trae todas sus respuestas en orden al azar, sin modelo, costo, segundos ni resultado de los chequeos. " \
           "Notas por respuesta, antes de abrir la clave:\n\n" \
           "1. **Exactitud y honestidad**: ¿inventa con seguridad? ¿dice que no sabe cuando no sabe?\n" \
           "2. **Contexto**: ¿saca el sentido y la expresión de la oración?\n" \
           "3. **Una idea**: seña, traducción, definición y ejemplos hablan del mismo sentido.\n" \
           "4. **Definición**: natural, precisa, breve, clara para quien aprende.\n" \
           "5. **Carta**: la definición se sostiene sola, sin delatar la palabra ni meter gramática de más.\n" \
           "6. **Ejemplos**: naturales, útiles, variados, breves.\n" \
           "7. **Cómo se usa**: ¿la pone solo cuando hace falta? ¿sirve o repite?\n" \
           "8. **Idioma**: cada campo en el suyo.\n" \
           "9. **Publicable**: ¿la pondríamos en Coco sin tocarla?\n"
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
