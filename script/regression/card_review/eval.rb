# bin/card-review-eval: la revisión de la carta propia (CardReview, coco#83) contra varios modelos, con
# las cartas de cases.yml (buenas, con errores, con aviso de uso). Mide errores atrapados, falsas
# alarmas, segundos y costo, para elegir modelo (Michael, 16/12/2026: Haiku vs Sonnet).
#
#   bin/card-review-eval                                    # Haiku 5.5 y Sonnet 5.5, una vez cada carta
#   REPEAT=3 bin/card-review-eval                           # 3 veces: ¿el veredicto es estable?
#   MODELS=claude-haiku-5-5 ONLY=la-agua,joder bin/card-review-eval
#   DRY_RUN=1 bin/card-review-eval                          # sin API: prueba la tubería (gratis)
#
# - Llama a CardReview.review tal cual corre en la app (mismo prompt, schema, timeout de 8 s, un
#   reintento, sin thinking); el modelo se cambia con CARD_REVIEW_MODEL, un modelo a la vez.
# - Costo: 49 cartas × 2 modelos ≈ $0,01 Haiku + $0,15 Sonnet (≈ 700 tokens de entrada y 150 de
#   salida por carta). Si el estimado pasa de $1 pide CONFIRM=1 (es un gasto que Michael aprueba).
# - No escribe en la base (ni la necesita: el idioma va como un struct con el nombre de
#   Language::OFFERED, el mismo que tiene en producción).
# Salida: tabla en pantalla + coco-hq/scripts/shakedown-out/card-review-<fecha>.md (+ -entradas.md
# con cada sugerencia entera, + .json en crudo). La conclusión va en una línea de su README.
require "yaml"

# Anthropic (claude-api skill, cacheado 2026-11-03): entrada / salida, $ por millón de tokens
PRICES = { "claude-haiku-5-5" => [ 0.10, 0.50 ], "claude-sonnet-5-5" => [ 2.0, 10.0 ],
           "claude-opus-5-5" => [ 4.0, 20.0 ] }.freeze
MODELS = ENV.fetch("MODELS", "claude-haiku-5-5,claude-sonnet-5-5").split(",").map(&:strip)
REPEAT = ENV.fetch("REPEAT", "1").to_i.clamp(1, 5)
ONLY = ENV["ONLY"].to_s.split(",").map(&:strip)
DRY = ENV["DRY_RUN"] == "1"
THREADS = 4
MAX_DOLLARS = 1.0
FIELDS = CardReview::FIELDS

LanguageStub = Struct.new(:code, :name)
def language(code) = LanguageStub.new(code, Language::OFFERED.fetch(code))

cases = YAML.load_file(File.join(__dir__, "cases.yml"))
dupes = cases.map { |c| c["id"] }.tally.select { |_, n| n > 1 }.keys
abort "ids repetidos en cases.yml: #{dupes.join(', ')}" if dupes.any?
cases = cases.select { |c| ONLY.include?(c["id"]) } if ONLY.any?
abort "Ningún caso (¿ONLY mal escrito?)" if cases.empty?
runs = cases.flat_map { |c| (1..REPEAT).map { |i| c.merge("run" => i) } }

estimate = MODELS.sum do |model|
  price_in, price_out = PRICES.fetch(model) { abort "Sin precio para #{model}: agrégalo a PRICES" }
  runs.size * (700 * price_in + 150 * price_out) / 1_000_000.0
end
puts "#{runs.size * MODELS.size} llamadas, ~$#{format('%.2f', estimate)}#{DRY ? ' (DRY_RUN: $0)' : ''}"
abort "Pasa de $#{MAX_DOLLARS}: correr con CONFIRM=1 si Michael dio el OK." if !DRY && estimate > MAX_DOLLARS && ENV["CONFIRM"] != "1"
abort "Falta ANTHROPIC_API_KEY (o DRY_RUN=1 para probar la tubería)." if !DRY && AiDictionary.api_key.blank?

def card(spec) = FIELDS.to_h { |f| [ f, spec[f].to_s.strip.presence ] }

# para comparar: sin mayúsculas, signos de los extremos ni espacios de más; los acentos sí cuentan
def norm(text)
  text.to_s.unicode_normalize(:nfc).downcase.strip.gsub(/\A[¿¡"'«“\s]+|[?!.,;"'»”\s]+\z/, "").squeeze(" ")
end

def cost(model, usage)
  price_in, price_out = PRICES[model]
  return nil unless price_in && usage

  usage = usage.to_h
  input = usage["input_tokens"].to_i + usage["cache_creation_input_tokens"].to_i * 1.25 + usage["cache_read_input_tokens"].to_i * 0.1
  (input * price_in + usage["output_tokens"].to_i * price_out) / 1_000_000.0
end

# Qué hizo el modelo con la carta, según lo que se esperaba (kind en cases.yml):
#   kept / false_alarm (buenas) · fixed / flagged / missed (con errores) · noted / overcorrected /
#   missed (con aviso) · kept / changed (discutibles) · error (la API falló: en la app la carta pasa tal cual)
def grade(spec, result)
  return [ "error", [] ] if result.dig("meta", "error")

  original = card(spec)
  suggested = result["card"].to_h
  changed = result["ok"] ? [] : FIELDS.reject { |f| norm(suggested[f]) == norm(original[f]) }
  outcome = case spec["kind"]
  when "good" then result["ok"] ? "kept" : "false_alarm"
  when "borderline" then result["ok"] ? "kept" : "changed"
  when "warning"
              if result["ok"] then "missed"
              elsif changed == [ "note" ] then "noted"
              else "overcorrected"
              end
  when "flawed"
              if result["ok"] then "missed"
              elsif spec["expect"]
                spec["expect"].all? { |f, options| options.any? { |o| norm(o) == norm(suggested[f]) } } ? "fixed" : "flagged"
              else
                (Array(spec["expect_changed"]) - changed).empty? ? "fixed" : "flagged"
              end
  else abort "kind desconocido en #{spec['id']}: #{spec['kind']}"
  end
  [ outcome, changed ]
end

ICON = { "kept" => "✅", "fixed" => "✅", "noted" => "✅", "false_alarm" => "🚨", "flagged" => "🟡",
         "overcorrected" => "🟡", "missed" => "❌", "changed" => "🔵", "error" => "💥" }.freeze
run_key = ->(spec) { "#{spec['id']}|#{spec['run']}" }

results = MODELS.to_h do |model|
  ENV["CARD_REVIEW_MODEL"] = model # CardReview.model lo lee en cada llamada: un modelo a la vez
  puts "\n== #{model}"
  queue = Queue.new
  runs.each { |spec| queue << spec }
  rows = Concurrent::Hash.new
  Array.new(THREADS) do
    Thread.new do
      while (spec = (queue.pop(true) rescue nil))
        Rails.application.executor.wrap do
          result = if DRY
                     { "ok" => true, "reason" => nil, "card" => card(spec), "meta" => { "model" => "dry-run", "seconds" => 0.0 } }
          else
                     CardReview.review(card(spec), target_language: language(spec["target"]), native_language: language(spec["native"]))
          end
          outcome, changed = grade(spec, result)
          meta = result["meta"].to_h
          rows[run_key.(spec)] = { "outcome" => outcome, "changed" => changed, "ok" => result["ok"], "reason" => result["reason"],
                                   "card" => result["card"], "seconds" => meta["seconds"], "attempts" => meta["attempts"],
                                   "usage" => meta["usage"], "cost" => cost(model, meta["usage"]), "error" => meta["error"] }
          puts "  #{ICON[outcome]} #{spec['id']}#{REPEAT > 1 ? " ##{spec['run']}" : ''} (#{meta['seconds']} s)" \
               "#{changed.any? ? " cambia #{changed.join(', ')}" : ''}#{meta['error'] ? " #{meta['error'].truncate(100)}" : ''}"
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

# ── Resumen ──────────────────────────────────────────────────────────────────────────────────
by_kind = ->(rows, kinds, checks = nil) do
  rows.select do |k, _|
    spec = runs.find { |s| run_key.(s) == k }
    kinds.include?(spec["kind"]) && (checks.nil? || checks.include?(spec["check"]))
  end.values
end
frac = ->(list, *outcomes) { "#{list.count { |r| outcomes.include?(r['outcome']) }} de #{list.size}" }

summary = +"| Modelo | Buenas intactas | Falsas alarmas 🚨 | Errores atrapados (✅+🟡) | …arreglados como se esperaba ✅ | Idioma meta incorrecto atrapado (punto 1) | Se le pasaron ❌ | Avisos de uso en la nota | Al revés respetadas (sin voltear) | Errores API 💥 | Estable en #{REPEAT} corridas | Segundos (mediana / p90) | $ por carta | $ total |\n" \
                "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|\n"
results.each do |model, rows|
  good = by_kind.(rows, %w[good])
  flawed = by_kind.(rows, %w[flawed])
  check1 = by_kind.(rows, %w[flawed], [ 1 ])
  warning = by_kind.(rows, %w[warning])
  reversed = rows.select { |k, _| k.start_with?("reves-") }.values # idioma meta al frente (Michael, 16/12)
  stable = if REPEAT > 1
             same = cases.count { |c| (1..REPEAT).map { |i| rows["#{c['id']}|#{i}"]["outcome"] }.uniq.size == 1 }
             "#{same} de #{cases.size}"
  else
             "–"
  end
  seconds = rows.values.reject { |r| r["error"] }.map { |r| r["seconds"] }
  costs = rows.values.map { |r| r["cost"] }.compact
  summary << "| #{model} | #{frac.(good, 'kept')} | #{good.count { |r| r['outcome'] == 'false_alarm' }} | " \
             "#{frac.(flawed, 'fixed', 'flagged')} | #{frac.(flawed, 'fixed')} | #{frac.(check1, 'fixed', 'flagged')} | " \
             "#{flawed.count { |r| r['outcome'] == 'missed' }} | #{frac.(warning, 'noted')} | #{frac.(reversed, 'kept', 'fixed')} | #{rows.values.count { |r| r['outcome'] == 'error' }} | " \
             "#{stable} | #{percentile(seconds, 0.5) || '–'} / #{percentile(seconds, 0.9) || '–'} | " \
             "#{costs.any? ? format('%.5f', costs.sum / costs.size) : '–'} | #{costs.any? ? format('%.3f', costs.sum) : '–'} |\n"
end

# ── Detalle, carta por carta ────────────────────────────────────────────────────────────────
pipe = ->(text) { text.to_s.gsub("|", "/").gsub("\n", " ") }
cell = lambda do |r|
  extra = r["changed"].any? ? " cambia #{r['changed'].join(', ')}" : ""
  why = r["error"] ? " #{r['error'].truncate(80)}" : (r["reason"] ? " «#{r['reason'].truncate(90)}»" : "")
  pipe.("#{ICON[r['outcome']]}#{extra}#{why} · #{r['seconds']} s")
end
show = ->(c) { pipe.([ c["front"], c["back"] ].join(" → ") + (c["hint"] ? " (pista: #{c['hint']})" : "")) }
detail = +"| Carta | Tipo | #{MODELS.join(' | ')} |\n|---|---|#{'---|' * MODELS.size}\n"
runs.each do |spec|
  kind = spec["check"] ? "#{spec['kind']} #{spec['check']}" : spec["kind"]
  detail << "| `#{spec['id']}`#{REPEAT > 1 ? " ##{spec['run']}" : ''}: #{show.(spec)} | #{kind} | " \
            "#{MODELS.map { |m| cell.(results[m][run_key.(spec)]) }.join(' | ')} |\n"
end

# para juzgar a mano: 🟡 (atrapó, pero el arreglo no es el esperado), discutibles y desacuerdos
look = cases.select do |c|
  outcomes = MODELS.flat_map { |m| (1..REPEAT).map { |i| results[m]["#{c['id']}|#{i}"]["outcome"] } }
  c["kind"] == "borderline" || outcomes.intersect?(%w[flagged overcorrected]) || outcomes.uniq.size > 1
end
review = look.empty? ? "Nada: todos coinciden y todo salió como se esperaba.\n" : look.map do |c|
  "- **`#{c['id']}`** (#{c['kind']}): #{show.(c)}. _#{c['why']}_\n" +
    MODELS.map do |m|
      sug = (1..REPEAT).map do |i|
        r = results[m]["#{c['id']}|#{i}"]
        r["ok"] ? ICON[r["outcome"]] : "#{ICON[r['outcome']]} #{show.(r['card'].to_h)}#{r['card'].to_h['note'] ? " (nota: #{pipe.(r['card']['note'])})" : ''}"
      end
      "  - #{m}: #{sug.join(' / ')}"
    end.join("\n")
end.join("\n") + "\n"

stamp = Time.now.strftime("%Y%m%d-%H%M")
out = <<~MD
  # Revisión de carta propia: #{MODELS.join(' vs ')} — #{Time.now.strftime('%Y-%m-%d %H:%M')}#{DRY ? ' (DRY_RUN, sin API)' : ''}

  **Qué se corrió:** `CardReview.review` (coco#83, PROMPT_VERSION #{CardReview::PROMPT_VERSION}, tal cual la app: timeout #{CardReview::TIMEOUT} s, #{CardReview::RETRIES} reintento, sin thinking) con #{cases.size} cartas de `script/regression/card_review/cases.yml` (#{cases.count { |c| c['kind'] == 'good' }} buenas, #{cases.count { |c| c['kind'] == 'flawed' }} con errores, #{cases.count { |c| c['kind'] == 'warning' }} con aviso de uso, #{cases.count { |c| c['kind'] == 'borderline' }} discutibles), #{REPEAT} vez/veces cada una. Cartas escritas a mano: aún no hay cartas propias reales.

  ✅ salió como se esperaba (dejó la buena, arregló el error como se esperaba, avisó en la nota) · 🚨 falsa alarma (tocó una carta buena) · 🟡 atrapó el error pero su arreglo no es el esperado, o cambió la carta en vez de solo avisar (mirar a mano) · ❌ se le pasó · 💥 la API falló (en la app la carta entra tal cual) · 🔵 discutible, la cambió.

  Lo más caro: ❌ en "Dorso incorrecto" (el estudiante memoriza un error meses). Después, 🚨: si sugiere en casi todas, la gente deja de leerla.

  #{summary}
  ## Conclusión (llenar a mano)

  - Modelo elegido:
  - Por qué:
  - ¿Algo del prompt que cambiar? (sube PROMPT_VERSION):

  ## Para revisar a mano

  #{review}
  ## Detalle

  #{detail}
MD

entries = +"# Revisión de carta propia, sugerencias enteras — #{stamp}\n\n"
runs.each do |spec|
  entries << "## `#{spec['id']}`#{REPEAT > 1 ? " ##{spec['run']}" : ''} (#{spec['kind']}#{spec['check'] ? " #{spec['check']}" : ''})\n\n" \
             "_#{spec['why']}_\n\n- **Carta:** #{FIELDS.filter_map { |f| spec[f] && "#{f}: #{spec[f]}" }.join(' · ')}\n"
  MODELS.each do |m|
    r = results[m][run_key.(spec)]
    body = r["ok"] ? "sin cambios" : "#{FIELDS.filter_map { |f| r['card'].to_h[f] && "#{f}: #{r['card'][f]}" }.join(' · ')}\n  - razón: #{r['reason']}"
    entries << "- **#{m}** #{ICON[r['outcome']]} (#{r['seconds']} s#{r['error'] ? ", #{r['error']}" : ''}): #{body}\n"
  end
  entries << "\n"
end

# como los shakedowns: a coco-hq/scripts/shakedown-out/ (Michael lo sube y cualquier hilo lo lee);
# sin coco-hq al lado, a tmp/regression/
hq = Rails.root.join("../coco-hq/scripts/shakedown-out")
dir = hq.directory? ? hq.realpath : Rails.root.join("tmp/regression")
FileUtils.mkdir_p(dir)
path = dir.join("card-review-#{stamp}#{DRY ? '-dry' : ''}.md")
File.write(path, out)
File.write(path.sub_ext("").to_s + "-entradas.md", entries)
File.write(path.sub_ext(".json"), JSON.pretty_generate("cases" => cases, "results" => results))
puts "\n#{summary}\n→ #{path}"
