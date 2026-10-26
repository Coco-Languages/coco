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

  # Las acepciones guardadas donde la unidad contiene la palabra buscada como palabra completa:
  # "onda" → "onda", "qué onda", "buena onda"; no "ondas" ni "hondazo". Son pocas (casi siempre
  # <10), así que caben enteras en el prompt del selector.
  def self.candidates_for(word, language:, native_language:, limit: 12)
    key = CaptureSearch.normalized_term(word).downcase
    return none if key.blank?

    whole_word = /(?<![\p{L}\p{N}])#{Regexp.escape(key)}(?![\p{L}\p{N}])/
    where(language: language, native_language: native_language)
      .where("unit_key LIKE ?", "%#{sanitize_sql_like(key)}%")
      .order(sense_examples_count: :desc).limit(50)
      .select { |sense| sense.unit_key.match?(whole_word) }
      .first(limit)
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
    sense_examples.create!(user: user, sentence: sentence.presence, context_url: context_url.presence, ai_response: ai_response)
  end

  # "Otros ejemplos reales": los tuyos siempre; los de otros solo si vienen de una página pública
  # (context_url), nunca de algo que escribieron ellos. Sin repetir la oración que estás viendo.
  def examples_for(user, except: nil, limit: 5)
    sense_examples.where.not(sentence: nil)
                  .where("sense_examples.user_id = ? OR sense_examples.context_url IS NOT NULL", user.id)
                  .order(created_at: :desc).to_a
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
end
