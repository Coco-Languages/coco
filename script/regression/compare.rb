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
# - Los tres proveedores con la política de la app (comparison.rb): la respuesta vacía se repite una vez, el texto se
#   arregla y la forma copiada se vacía. El costo cuenta todo lo cobrado, también lo que falló.
# - BUDGET=20 deja de llamar si el gasto medido pasa de $20 (lo que queda, ⏭️ sin hacer, no cuenta como error). Cada fila del .json guarda la respuesta entera y su
#   meta (modelo, stop_reason, tokens, segundos).
# - Cabeza = segundos hasta tener unidad, lema, gloss y banda (streaming, como la app); total = todo.
# - Precios por millón de tokens en PRICES (entrada/salida/lectura de caché/escritura de caché);
#   PRICES_OVERRIDE="gpt-6.1-sol=2/10/0.2/2" los corrige.
# - Un caso `known` de cases.yml cuenta como limitación conocida solo si dice cuál es el fallo (known_if) y no
#   falló en nada más; si no, es un fallo nuevo. La clave lista cada fallo con la oración, lo esperado y lo que salió.
# - Más de MAX_CALLS llamadas (~$1) pide CONFIRM=1: es un gasto que Michael aprueba.
# Salida: tabla en pantalla + coco-hq/scripts/shakedown-out/compare-<fecha>.md (+ -entradas.md y .json).
require "yaml"
require_relative "comparison" # precios, tokens, costo, política de cada proveedor, tipos de fallo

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
abort "Falta ANTHROPIC_API_KEY." if MODELS.any? { |m| claude?(m) } && AiDictionary.api_key.blank?
abort "Falta OPENAI_API_KEY." if MODELS.any? { |m| !claude?(m) && !gemini?(m) } && OpenAiDictionary.api_key.blank?
abort "Falta GEMINI_API_KEY." if MODELS.any? { |m| gemini?(m) } && GeminiDictionary.api_key.blank?
word_key = ->(spec) { "#{spec['target']}|#{spec['word']}|#{spec['sentence']}" }
key = ->(spec) { "#{word_key.(spec)}|#{spec['run']}" }

ICON = { "ok" => "✅", "meaning" => "❌", "analysis" => "🔶", "wording" => "✏️", "unknown" => "🤷", "error" => "💥", "skipped" => "⏭️" }.freeze
# BUDGET=20: si el gasto medido de la corrida (todo lo cobrado, también lo que falló) pasa de $20, las llamadas que
# faltan no se hacen (⏭️). No cuentan como error: la tabla dice cuántas quedaron sin hacer y el acierto es sobre las hechas.
BUDGET = ENV["BUDGET"].presence&.to_f
spent = Concurrent::AtomicReference.new(0.0)
run = { "started_at" => Time.now.iso8601, "commit" => git_version, "app_prompt" => AiDictionary::PROMPT_FINGERPRINT,
        "models" => MODELS, "cases" => cases.size, "repeat" => REPEAT, "blind" => BLIND, "budget" => BUDGET,
        "prices" => MODELS.to_h { |m| [ m, PRICES[model_name(m)] ] }, "prompts" => {} }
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
          name, effort = base.split(":")
          config = { "model" => name, "effort" => effort }
          result = compare_lookup(model, spec)
          problems = check(spec, result.data, spec["word"])
          gloss = result.data["short_gloss"].to_h
          verdict = outcome(spec, result.data, problems)
          usages = billed_usages(meta: result.meta)
          dollars = cost(model, usages)
          spent.update { |total| total + dollars.to_f }
          useful = first_useful(result.data, result.meta)
          rows[key.(spec)] = { "outcome" => verdict, "known" => known_failure?(spec, problems), "problems" => problems,
                               "config" => config.merge("sent_to" => result.meta["model"]), "retried" => result.meta.key?("unusable_usage"),
                               "tokens" => total_tokens(usages), "seconds" => total_seconds(result.meta),
                               "head_seconds" => result.meta["head_seconds"], "first_useful_seconds" => useful,
                               "reasoning" => total_tokens(usages)["reasoning"],
                               "cost" => dollars, "data" => result.data, "meta" => result.meta,
                               "gloss" => [ gloss["disambiguator"], gloss["translation"] ].compact_blank.join(" · ") }
          puts BLIND ? "  · #{rows.size} de #{cases.size}" : "  #{ICON[verdict]} #{spec['word']} (#{useful} / #{total_seconds(result.meta)} s)#{problems.empty? ? '' : " #{problems.join('; ')}"}"
        rescue StandardError => e
          # lo que falló también se paga (una respuesta cortada puede llevar miles de tokens): se cuenta
          usages = billed_usages(error: (e if e.respond_to?(:usages)))
          dollars = cost(model, usages) if usages.any?
          spent.update { |total| total + dollars.to_f }
          rows[key.(spec)] = { "outcome" => "error", "problems" => [ "ERROR #{e.message.truncate(300)}" ], "gloss" => "",
                               "config" => config, "tokens" => (total_tokens(usages) if usages.any?), "cost" => dollars,
                               "error_usages" => usages.presence }.compact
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
summary = +"| Modelo | Bien (de las hechas) | Limitación conocida | Fallos nuevos ❌ / 🔶 / ✏️ / 🤷 | Errores (cortadas) | Repetidas por vacías | Sin hacer |" \
           "#{" Palabras bien #{(0..REPEAT).to_a.reverse.map { |n| "#{n}/#{REPEAT}" }.join(' · ')} |" if REPEAT > 1}" \
           " Primero útil s (mediana / p90) | Total s (mediana / p90) | Entrada (tokens, prom.; % de caché) | Salida (tokens, prom.) |" \
           " Razonamiento (tokens, prom.; respuestas con razonamiento) | Notas de uso | $ por búsqueda | $ total |\n" \
           "|---|---|---|---|---|---|---|#{'---|' if REPEAT > 1}---|---|---|---|---|---|---|---|\n"
results.each do |model, rows|
  all = rows.values
  done = all.select { |r| r["tokens"] && r["data"] }
  fresh = ->(kind) { all.count { |r| r["outcome"] == kind && !r["known"] } }
  errors = all.select { |r| r["outcome"] == "error" }
  answered = all.reject { |r| %w[error skipped].include?(r["outcome"]) }
  cut = errors.count { |r| r["problems"].join.match?(/incompleta|max_tokens|MAX_TOKENS|schema_enforcement/) }
  by_word = cases.group_by { |c| word_key.(c) }.transform_values { |specs| specs.count { |c| rows[key.(c)]["outcome"] == "ok" } }
  costs = all.map { |r| r["cost"] }.compact # también lo que falló: se pagó
  input = done.sum { |r| r["tokens"]["input"] }
  read = done.sum { |r| r["tokens"]["read"] }
  senses = all.select { |r| r["data"] && r["data"]["detected_case"] != "native_language" }
  attempted = all.size - all.count { |r| r["outcome"] == "skipped" }
  summary << "| #{model} | #{all.count { |r| r['outcome'] == 'ok' }} de #{answered.size + errors.size} | #{all.count { |r| r['known'] }} | " \
             "#{%w[meaning analysis wording unknown].map(&fresh).join(' / ')} | #{errors.size} (#{cut}) | " \
             "#{all.count { |r| r['retried'] }} | #{all.count { |r| r['outcome'] == 'skipped' }} |" \
             "#{" #{REPEAT.downto(0).map { |n| by_word.values.count(n) }.join(' · ')} |" if REPEAT > 1}" \
             " #{pair.(all.map { |r| r["first_useful_seconds"] })} | #{pair.(all.map { |r| r["seconds"] })} | " \
             "#{avg.(done.map { |r| r['tokens']['input'] })}; #{input.positive? ? (100.0 * read / input).round : '–'}% | " \
             "#{avg.(done.map { |r| r['tokens']['output'] })} | " \
             "#{avg.(done.map { |r| r['tokens']['reasoning'] })}; #{done.count { |r| r['tokens']['reasoning'].positive? }} de #{done.size} | " \
             "#{senses.count { |r| usage_note?(r['data']) }} de #{senses.size} | " \
             "#{costs.any? && attempted.positive? ? format('%.4f', costs.sum / attempted) : '?'} | #{costs.any? ? format('%.3f', costs.sum) : '?'} |\n"
end

# Cada fallo con la oración, lo esperado y lo que salió; los conocidos aparte, y los errores de API con su mensaje
failures = +""
results.each do |model, rows|
  bad = cases.filter_map { |c| (r = rows[key.(c)])["outcome"] == "ok" ? nil : [ c, r ] }
  next if bad.empty?

  failures << "\n### #{model}\n\n"
  bad.sort_by { |_, r| [ r["known"] ? 1 : 0, %w[error meaning analysis wording unknown skipped].index(r["outcome"]).to_i ] }.each do |spec, r|
    failures << "- #{ICON[r['outcome']]} #{'(conocida) ' if r['known']}**#{spec['word']}** («#{spec['sentence']}»)\n"
    known_note = if r["known"] then " · limitación conocida: #{spec['known']}"
                 elsif spec["known"] then " · el caso tiene una limitación conocida (#{spec['known']}), pero #{spec['known_if'] ? 'este fallo no es ese' : 'no dice qué fallo es: cuenta como nuevo'}"
                 end
    failures << "  - Se espera: #{expected_summary(spec)}#{known_note}\n"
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
      "Primero útil = cuando quien busca ve algo: la cabeza (palabra y gloss); en «¿cómo digo?», la primera opción exact, o la respuesta entera si no hay ninguna (la app no pinta la cabeza sola). " \
      "Total = la respuesta entera, con la vacía que se repitió. $ = todo lo cobrado, también respuestas vacías, cortadas o con error. " \
      "Limitación conocida = el caso dice cuál es su fallo (known_if) y no falló en nada más. En cada celda: primero útil/total en segundos y costo.\n\n" \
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
