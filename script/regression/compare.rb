# bin/compare: los mismos casos de cases.yml contra varios modelos (Claude y OpenAI), con el mismo
# prompt y schema, para comparar acierto, segundos y costo. No escribe en la base ni toca last.json.
#
#   MODELS=claude-sonnet-5-5,gpt-6.1-sol,gpt-6.1-sol:low bin/compare
#
# - Un modelo que empieza con "claude" va por AiDictionary.lookup tal cual corre en la app (sin
#   thinking); "claude-sonnet-5-5:low" lo hace pensar a ese esfuerzo (low, medium, high).
#   Cualquier otro va por OpenAiDictionary (necesita OPENAI_API_KEY); ":esfuerzo" al final fija el
#   razonamiento de OpenAI (none, minimal, low, medium, high: según el modelo).
# - REPEAT=3 corre cada caso 3 veces (para ver si un acierto es suerte).
# - ONLY=fristalero,chamba corre solo esos casos.
# - Precios por millón de tokens en PRICES; los de OpenAI salen de agregadores (nov 2026) y pueden
#   estar mal: PRICES_OVERRIDE="gpt-6.1-sol=2/10" los corrige.
# - Más de MAX_CALLS llamadas (~$1) pide CONFIRM=1: es un gasto que Michael aprueba.
# Salida: tabla en pantalla + tmp/regression/compare-<fecha>.md.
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
REPEAT = ENV.fetch("REPEAT", "1").to_i.clamp(1, 5)
cases = cases.flat_map { |c| (1..REPEAT).map { |i| c.merge("run" => i) } }
calls = cases.size * MODELS.size
abort "#{calls} llamadas (~$#{(calls * 0.02).round(2)} con Sonnet; más con modelos caros): correr con CONFIRM=1 si Michael dio el OK." if calls > MAX_CALLS && ENV["CONFIRM"] != "1"
abort "Falta ANTHROPIC_API_KEY." if MODELS.any? { |m| m.start_with?("claude") } && AiDictionary.api_key.blank?
abort "Falta OPENAI_API_KEY." if MODELS.any? { |m| !m.start_with?("claude") } && OpenAiDictionary.api_key.blank?

def claude?(model) = model.start_with?("claude")

def lookup(model, spec)
  args = { word_or_phrase: spec["word"], context_sentence: spec["sentence"],
           target_language: Language::OFFERED.fetch(spec["target"]), native_language: Language::OFFERED.fetch(spec["native"]) }
  if claude?(model)
    AiDictionary.lookup(**args)
  else
    name, effort = model.split(":")
    OpenAiDictionary.lookup(model: name, effort: effort, **args)
  end
end

# dólares de una llamada, con caché: Anthropic cobra la escritura a 1,25x y la lectura a 0,1x;
# OpenAI cuenta lo cacheado dentro de input_tokens y lo cobra a ~0,1x
def cost(model, usage)
  price_in, price_out = PRICES[model.split(":").first]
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

key = ->(spec) { "#{spec['target']}|#{spec['word']}|#{spec['sentence']}|#{spec['run']}" }
# results[model][key] = { problems:, gloss:, seconds:, cost: }
results = MODELS.to_h do |model|
  if claude?(model) # AiDictionary los lee en cada llamada
    name, effort = model.split(":")
    ENV["AI_DICTIONARY_MODEL"] = name
    ENV["AI_DICTIONARY_EFFORT"] = effort
  end
  puts "\n== #{model}"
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
          rows[key.(spec)] = { "problems" => problems, "seconds" => result.meta["seconds"], "cost" => cost(model, result.meta["usage"]),
                               "gloss" => [ gloss["disambiguator"], gloss["translation"] ].compact_blank.join(" · ") }
          puts "  #{problems.empty? ? '✅' : '❌'} #{spec['word']} (#{result.meta['seconds']} s)#{problems.empty? ? '' : " #{problems.join('; ')}"}"
        rescue StandardError => e
          rows[key.(spec)] = { "problems" => [ "ERROR #{e.message.truncate(120)}" ], "seconds" => nil, "cost" => nil, "gloss" => "" }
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

summary = +"| Modelo | Bien | Segundos (mediana / p90) | $ por búsqueda | $ total |\n|---|---|---|---|---|\n"
results.each do |model, rows|
  ok = rows.values.count { |r| r["problems"].empty? }
  seconds = rows.values.map { |r| r["seconds"] }
  costs = rows.values.map { |r| r["cost"] }.compact
  per = costs.any? ? format("%.4f", costs.sum / costs.size) : "?"
  total = costs.any? ? format("%.3f", costs.sum) : "?"
  summary << "| #{model} | #{ok} de #{rows.size} | #{percentile(seconds, 0.5)} / #{percentile(seconds, 0.9)} | #{per} | #{total} |\n"
end

detail = +"| Caso | #{MODELS.join(' | ')} |\n|---|#{'---|' * MODELS.size}\n"
cases.each do |spec|
  cells = MODELS.map do |model|
    r = results[model][key.(spec)]
    "#{r['problems'].empty? ? '✅' : '❌'} #{r['gloss']}#{r['problems'].empty? ? '' : " (#{r['problems'].join('; ')})"}".gsub("|", "/")
  end
  detail << "| #{spec['word']} (#{spec['target']})#{REPEAT > 1 ? " ##{spec['run']}" : ''} | #{cells.join(' | ')} |\n"
end

out = "# Comparación — #{Time.now.strftime('%Y-%m-%d %H:%M')}\n\nSegundos = respuesta completa sin streaming (en la app la cabeza sale antes).\n\n#{summary}\n#{detail}"
dir = Rails.root.join("tmp/regression")
FileUtils.mkdir_p(dir)
path = dir.join("compare-#{Time.now.strftime('%Y%m%d-%H%M')}.md")
File.write(path, out)
puts "\n#{summary}\nDetalle: #{path}"
