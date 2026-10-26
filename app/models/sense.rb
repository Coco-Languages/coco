# Una acepción del diccionario de Coco: una unidad ("banco", "qué onda") con UN sentido, más las
# oraciones reales donde alguien la buscó (sense_examples). Es global: la respuesta no depende de
# quién pregunta. La crea la primera búsqueda que no encuentra acepción (ver SensePicker).
class Sense < ApplicationRecord
  belongs_to :language
  belongs_to :native_language, class_name: "Language", optional: true
  has_many :sense_examples, dependent: :delete_all
  has_many :captured_terms, dependent: :nullify

  # Lo que sí depende de la oración: al reusar la acepción en otra oración, sobra.
  CONTEXT_FIELDS = %w[contextual_meaning relation_to_primary].freeze

  # Sitios donde lo que se lee es privado (correo, chats, documentos, IAs): una oración capturada
  # ahí nunca se le muestra a otro usuario, aunque traiga URL.
  PRIVATE_HOSTS = /(\A|\.)(mail\.google|docs\.google|drive\.google|web\.whatsapp|whatsapp|outlook\.(live|office)|
                    office|teams\.microsoft|messenger|facebook|instagram|discord|slack|notion|chatgpt|claude|
                    gemini\.google|telegram|signal|linkedin|localhost|vercel\.app|railway\.app)\b/x

  # Las acepciones guardadas donde la unidad contiene la palabra buscada como palabra completa:
  # "onda" → "onda", "qué onda", "buena onda"; no "ondas" ni "hondazo". Son pocas (casi siempre
  # <10), así que caben enteras en el prompt del selector.
  def self.candidates_for(word, language:, native_language:, limit: 12)
    key = CaptureSearch.normalized_term(word).downcase
    return none if key.blank?

    # palabra completa en SQL, antes del límite: con LIKE + límite, una palabra corta ("la", "de")
    # se perdía entre las 50 unidades más populares que la contienen. Cada signo se escapa (en las
    # regex de Postgres, \ + no alfanumérico = literal).
    escaped = key.gsub(/[^\p{L}\p{N}\s]/) { |char| "\\#{char}" }
    where(language: language, native_language: native_language)
      .where("unit_key ~ ?", "(^|[^[:alnum:]_])#{escaped}([^[:alnum:]_]|$)")
      .order(sense_examples_count: :desc).limit(limit)
  end

  # Una respuesta del AI Dictionary → acepción nueva, con esa búsqueda como primer ejemplo.
  def self.record!(data:, searched:, language:, native_language:)
    unit = CaptureSearch.normalized_term(data["analyzed_unit"].presence || searched)
    create!(language: language, native_language: native_language, unit: unit, unit_key: unit.downcase, data: data)
  end

  # La respuesta lista para mostrar en OTRA oración: sin lo que explicaba la oración original, y
  # con analyzed_unit relativo a lo que se buscó ahora (la UI avisa si la unidad es otra).
  def data_for(searched)
    copy = data.deep_dup
    copy["analyzed_unit"] = CaptureSearch.normalized_term(searched).casecmp?(unit) ? nil : unit
    (copy["meaning"] || {}).each_value do |version|
      CONTEXT_FIELDS.each { |field| version[field] = nil if version.is_a?(Hash) && version.key?(field) }
    end
    copy
  end

  # Lo que lee el selector para distinguir esta acepción de las otras.
  def description
    gloss = data["short_gloss"] || {}
    meaning = data.dig("meaning", "native_language_version", "primary_meaning") ||
              data.dig("meaning", "target_language_version", "primary_meaning") || data["brief_meaning"]
    [ unit, [ gloss["disambiguator"], gloss["translation"] ].compact_blank.join(" "), meaning.to_s.truncate(200) ]
      .compact_blank.join(" — ")
  end

  def add_example!(user:, sentence:, context_url:, ai_response:)
    sense_examples.create!(user: user, sentence: sentence.presence, context_url: self.class.public_origin(context_url),
                           ai_response: ai_response)
  end

  # De la URL donde se capturó solo se guarda el origen ("https://elpais.com"): la ruta y la query
  # pueden traer tokens o ids privados. Solo http(s) (un javascript: en un href es XSS) y nunca un
  # sitio privado (PRIVATE_HOSTS): esos ejemplos quedan sin URL y solo los ve su dueño.
  def self.public_origin(url)
    uri = URI.parse(url.to_s.strip)
    return nil unless uri.is_a?(URI::HTTP) && uri.host.present? && !uri.host.downcase.match?(PRIVATE_HOSTS)

    "#{uri.scheme}://#{uri.host.downcase}"
  rescue URI::InvalidURIError
    nil
  end

  # "Otros ejemplos reales": los tuyos siempre; los de otros solo si vienen de una página pública
  # (context_url, ver public_origin), nunca de algo que escribieron ellos. Sin repetir la oración
  # que estás viendo.
  def examples_for(user, except: nil, limit: 5)
    sense_examples.where.not(sentence: nil)
                  .where("sense_examples.user_id = ? OR sense_examples.context_url IS NOT NULL", user.id)
                  .order(created_at: :desc).limit(50).to_a
                  .uniq { |example| example.sentence.squish.downcase }
                  .reject { |example| except.present? && example.sentence.squish.casecmp?(except.to_s.squish) }
                  .first(limit)
  end

  # Lo que la UI necesita de la acepción de una entrada: la API (`sense`) y la página del término.
  # rejectable = la respuesta salió de reusar la acepción, así que "¿No es este sentido?" aplica.
  def self.summary_for(term, user)
    return nil if term.sense.nil?

    latest = term.ai_responses.select { |r| r.question.nil? }.max_by(&:created_at)
    { "id" => term.sense_id,
      "rejectable" => latest&.meta.to_h["reused_sense"] == true,
      "examples" => term.sense.examples_for(user, except: latest&.meta.to_h["context_sentence"]).map(&:as_json) }
  end

  # Fusiona esta acepción (duplicada) en `target`: ejemplos, entradas y respuestas pasan a target,
  # y esta se borra. Si un usuario queda con dos entradas de la misma acepción, se juntan en la
  # más vieja (su estado más avanzado gana, y sus búsquedas y cartas pasan a ella).
  def merge_into!(target)
    transaction do
      sense_examples.update_all(sense_id: target.id)
      AiResponse.where("meta->>'sense_id' = ?", id.to_s)
                .update_all([ "meta = jsonb_set(meta, '{sense_id}', to_jsonb(?::bigint))", target.id ])
      captured_terms.each do |term|
        keeper = CapturedTerm.where(user_id: term.user_id, language_id: term.language_id, sense_id: target.id)
                             .where.not(id: term.id).order(:created_at).first
        keeper ? self.class.fold_term!(term, into: keeper) : term.update!(sense_id: target.id)
      end
      Sense.reset_counters(target.id, :sense_examples)
      reload.destroy!
    end
  end

  STATE_RANK = { "captured" => 0, "discarded" => 0, "on_list" => 1, "learned" => 2 }.freeze

  def self.fold_term!(term, into:)
    term.ai_responses.update_all(captured_term_id: into.id)
    term.flashcards.update_all(captured_term_id: into.id)
    into.update!(state: term.state) if STATE_RANK[term.state] > STATE_RANK[into.state]
    term.reload.destroy!
  end
end
