# Lo que bin/compare (compare.rb) hace con cada llamada, aparte para poder probarlo sin la API
# (spec/script/regression_compare_spec.rb): a qué proveedor va, con qué política, cuánto costó, cuánto esperó
# quien busca y qué tipo de fallo es.
require_relative "checks"
require_relative "openai_dictionary"
require_relative "gemini_dictionary"

# Dólares por millón de tokens: entrada, salida, lectura de caché, escritura de caché. Verificado el 30 y 31/12/2026:
# Anthropic en la skill claude-api (Sonnet 5.5/5.6 y Opus 5.5/5.6 leen la caché a 0,05x; escritura 1,25x);
# gpt-6.2-sol en developers.openai.com/api/docs/models/gpt-6.2-sol (hasta 272k de entrada); gemini-helium en
# aistudio.google.com/docs/pricing (caché implícita a 0,075, sin escritura que cobrar). El razonamiento se cobra
# como salida en los tres. Los gpt-6.1/6 son de noviembre (agregadores): lectura 0,1x supuesta.
PRICES = {
  "claude-haiku-5-5" => [ 0.10, 0.50, 0.01, 0.125 ], "claude-sonnet-5-5" => [ 2.0, 10.0, 0.10, 2.50 ],
  "claude-sonnet-5-6" => [ 2.0, 10.0, 0.10, 2.50 ], "claude-opus-5-5" => [ 4.0, 20.0, 0.20, 5.0 ],
  "claude-opus-5-6" => [ 4.0, 20.0, 0.20, 5.0 ], "claude-fable-5-2" => [ 8.0, 40.0, 0.20, 10.0 ],
  "gpt-6.2-sol" => [ 2.0, 10.0, 0.10, 2.50 ], "gemini-helium" => [ 1.50, 7.50, 0.075, 0.0 ],
  "gpt-6-astra" => [ 10.0, 50.0, 1.0, 10.0 ], "gpt-6.1-sol" => [ 2.0, 10.0, 0.20, 2.0 ], "gpt-6.1-terra" => [ 1.0, 5.0, 0.10, 1.0 ],
  "gpt-6-luna" => [ 0.10, 0.50, 0.01, 0.10 ]
}.merge(ENV["PRICES_OVERRIDE"].to_s.split(",").to_h { |pair| m, p = pair.split("="); [ m.strip, p.split("/").map(&:to_f) ] })

def claude?(model) = model.start_with?("claude")
def gemini?(model) = model.start_with?("gemini")
def model_name(model) = model.split("@").first.split(":").first

# Los tres proveedores con la misma política que la app (Michael y ChatGPT, 2026-12-31: si no, no se comparan igual):
# Claude va por AiDictionary.lookup tal cual corre en la app; OpenAI y Gemini pasan por app_policy, que repite
# una vez la respuesta vacía como AiDictionary.lookup. Los tres arreglan el texto (AiText) y vacían la forma
# copiada de la oración (without_untranslated_form) en su adaptador.
def compare_lookup(model, spec)
  args = lookup_args(spec)
  return AiDictionary.lookup(**args) { |_head| } if claude?(model) # con bloque va en streaming: meta trae head_seconds

  name, effort = model.split("@").first.split(":")
  adapter = gemini?(model) ? GeminiDictionary : OpenAiDictionary
  app_policy { adapter.lookup(model: name, effort: effort, **args) }
end

# Lo de AiDictionary.lookup para una respuesta vacía (DictionaryAnswer#missing): se repite una vez; dos veces es un
# error. La primera queda en meta con el prefijo unusable_ (costo y segundos), y los relojes cuentan desde que se buscó.
def app_policy
  result = yield
  missing = DictionaryAnswer.new(result.data).missing
  return result if missing.empty?

  first = result.meta
  begin
    result = yield
  rescue AiDictionary::Error => e
    e.usages = [ first["usage"], *e.usages ].compact
    raise
  end
  missing_again = DictionaryAnswer.new(result.data).missing
  if missing_again.any?
    raise AiDictionary::Error.new("Respuesta sin #{missing_again.join(', ')}, dos veces").tap { |e| e.usages = [ first["usage"], result.meta["usage"] ].compact }
  end

  waited = first["seconds"].to_f
  clocks = result.meta.slice("head_seconds", "first_option_seconds").compact.transform_values { |seconds| (seconds + waited).round(2) }
  AiDictionary::Result.new(result.data, result.meta.merge(clocks).merge("unusable_missing" => missing,
                                                                         **first.slice("model", "seconds", "usage").transform_keys { |key| "unusable_#{key}" }))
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

# Todo lo cobrado por una búsqueda: la respuesta, la vacía que se repitió (unusable_usage) y, si falló, lo que
# traiga el error (una respuesta cortada también se paga)
def billed_usages(meta: nil, error: nil)
  [ meta&.dig("usage"), meta&.dig("unusable_usage"), *error&.usages ].compact
end

def total_tokens(usages)
  usages.map { |usage| tokens(usage) }.each_with_object(Hash.new(0)) { |t, sum| t.each { |k, v| sum[k] += v } }
end

# dólares: lo no cacheado a precio de entrada, la caché a su precio, la salida (con el razonamiento) a la suya
def cost(model, usages)
  price_in, price_out, price_read, price_write = PRICES[model_name(model)]
  return nil unless price_in

  t = total_tokens(Array.wrap(usages))
  ((t["input"] - t["read"] - t["write"]) * price_in + t["read"] * (price_read || price_in * 0.1) +
    t["write"] * (price_write || price_in * 1.25) + t["output"] * price_out) / 1_000_000.0
end

# Lo que esperó quien busca: con la respuesta vacía que se repitió, las dos
def total_seconds(meta)
  (meta["seconds"].to_f + meta["unusable_seconds"].to_f).round(2)
end

# Lo primero útil que ve quien busca. «¿Cómo digo?»: la app no pinta la cabeza sola, espera a la primera opción
# exact; sin ninguna, lo ve todo junto al final (total). Lo demás: la cabeza, palabra y gloss.
def first_useful(data, meta)
  if data["detected_case"] == "native_language"
    meta["first_option_seconds"] || total_seconds(meta)
  else
    meta["head_seconds"] || total_seconds(meta)
  end
end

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

# ¿El caso falló solo por su limitación conocida? Aquí, a diferencia de run.rb, solo si el caso dice cuál es el
# fallo conocido (known_if) y todos sus problemas lo cumplen: un `known` sin known_if taparía cualquier fallo nuevo
# de ese caso, y entre modelos eso esconde diferencias (ChatGPT, 2026-12-31).
def known_failure?(spec, problems)
  spec["known"].present? && spec["known_if"].present? && problems.any? &&
    problems.all? { |p| !p.start_with?("ERROR") && p.match?(spec["known_if"]) }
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
