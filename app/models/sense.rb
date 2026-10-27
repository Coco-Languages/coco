# Una acepción del diccionario de Coco: un lema ("banco", "correr", "qué onda") con UN sentido, más
# las oraciones reales donde alguien lo buscó (sense_examples). Es global: la respuesta no depende
# de quién pregunta. La crea la primera búsqueda que no encuentra acepción (ver SensePicker).
#
# Una sola acepción por idioma meta, para todos los nativos: lo que depende del idioma nativo vive
# en sus traducciones (SenseTranslation, la respuesta completa para ese nativo). `data` es la
# respuesta con que nació; de ella el selector lee solo la parte en idioma meta (#description).
#
# "gloss" (short_gloss en data) = el resumen de una línea junto al término: disambiguator (seña
# corta en idioma meta, "transportar a otro lugar") + translation (equivalente en tu nativo,
# "carry, take"). El disambiguator es de la acepción; la translation, de cada traducción.
class Sense < ApplicationRecord
  belongs_to :language
  belongs_to :lemma
  has_many :translations, class_name: "SenseTranslation", dependent: :delete_all
  has_many :sense_examples, dependent: :delete_all
  has_many :captured_terms, dependent: :nullify
  # fusionada en otra (merge_into!): queda como historia, nunca se vuelve a elegir
  belongs_to :merged_into, class_name: "Sense", optional: true

  scope :live, -> { where(merged_into_id: nil) }

  # Lo que sí depende de la oración: solo vive en ai_responses, nunca en la acepción ni en sus
  # traducciones (without_context). most_common_meaning es de la acepción y se queda.
  CONTEXT_FIELDS = %w[contextual_meaning].freeze

  # Sitios donde lo que se lee es privado (correo, chats, documentos, IAs): una oración capturada
  # ahí nunca se le muestra a otro usuario, aunque traiga URL.
  PRIVATE_HOSTS = /(\A|\.)(mail\.google|docs\.google|drive\.google|web\.whatsapp|whatsapp|outlook\.(live|office)|
                    office|teams\.microsoft|messenger|facebook|instagram|discord|slack|notion|chatgpt|claude|
                    gemini\.google|telegram|signal|linkedin|localhost|vercel\.app|railway\.app)\b/x

  delegate :text, to: :lemma, prefix: true

  # Las acepciones guardadas de los lemas posibles de la palabra buscada (ver Lemma.possible_for):
  # "corriste" → las de "correr"; "onda" → "onda", "qué onda", "buena onda". Son pocas (casi
  # siempre <10), así que caben enteras en el prompt del selector. Primero las del lema mismo,
  # después las locuciones: con una palabra corta ("la", "de") las locuciones son muchas.
  def self.candidates_for(word, language:, context: nil, limit: 12)
    live.joins(:lemma).preload(:lemma).where(lemma_id: Lemma.possible_for(word, language: language, context: context).select(:id))
                 .order(Arel.sql("lemmas.key LIKE '% %'"), sense_examples_count: :desc, id: :asc).limit(limit)
  end

  # Una respuesta del AI Dictionary → acepción nueva de ese lema, ya traducida a ese nativo.
  def self.record!(data:, lemma:, native_language:)
    transaction do
      sense = create!(language_id: lemma.language_id, lemma: lemma, data: without_context(data))
      sense.translate!(native_language, data)
      sense
    end
  end

  def translation_for(native_language)
    translations.find_by(native_language_id: native_language&.id)
  end

  # La respuesta completa de la IA para otro nativo pasa a ser la traducción de esta acepción.
  # Si ya la tenía, se queda la primera (como la banda: la primera medición gana).
  def translate!(native_language, data)
    # find_by antes: el índice único no frena dos nil (NULL ≠ NULL en Postgres)
    translations.find_by(native_language_id: native_language&.id) ||
      translations.create_or_find_by!(native_language_id: native_language&.id) { |translation| translation.data = self.class.without_context(data) }
  end

  # La respuesta sin lo que explicaba la oración donde se buscó (CONTEXT_FIELDS): lo que se guarda
  # como acepción o traducción sirve para cualquier oración.
  def self.without_context(data)
    copy = data.deep_dup
    (copy["meaning"] || {}).each_value do |version|
      CONTEXT_FIELDS.each { |field| version[field] = nil if version.is_a?(Hash) && version.key?(field) }
    end
    copy
  end

  # La respuesta lista para mostrar en OTRA oración (quizás con otra forma: "corre" en vez de
  # "corrió"), en la traducción de ese nativo: sin lo que explicaba la oración original, con el
  # lema, y con analyzed_unit solo si es una locución que no es lo que se buscó (la UI avisa:
  # "onda" → "qué onda"). nil si todavía no está traducida a ese nativo.
  def data_for(searched, native_language)
    data = translation_for(native_language)&.data
    return nil if data.nil?

    copy = self.class.without_context(data)
    copy["lemma"] = lemma_text
    copy["analyzed_unit"] = lemma.locution? && Lemma.key_for(searched) != lemma.key ? lemma_text : nil
    copy
  end

  # Lo que lee el selector para distinguir esta acepción de las otras: solo la parte en idioma meta,
  # que es la misma para todos los nativos.
  def description
    meaning = data.dig("meaning", "target_language_version", "primary_meaning") || data["brief_meaning"]
    [ lemma_text, data.dig("short_gloss", "disambiguator"), meaning.to_s.truncate(200) ].compact_blank.join(" — ")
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
  # y esta queda como historia (merged_into, merged_at y meta: por qué se fusionó), sin borrarse.
  # Si un usuario queda con dos entradas de la misma acepción, se juntan en la más vieja (su
  # estado más avanzado gana, y sus búsquedas y cartas pasan a ella).
  def merge_into!(target, meta = {})
    raise ArgumentError, "solo se fusionan acepciones vivas" if merged_into_id || target.merged_into_id || target.id == id

    transaction do
      sense_examples.update_all(sense_id: target.id)
      # las traducciones a nativos que target no tenía pasan a target; las demás sobran
      # (el nativo nil va aparte: NOT IN nunca incluye los NULL)
      taken = target.translations.pluck(:native_language_id)
      movable = translations.where.not(native_language_id: nil).where.not(native_language_id: taken.compact)
      movable = movable.or(translations.where(native_language_id: nil)) unless taken.include?(nil)
      movable.update_all(sense_id: target.id)
      AiResponse.where("meta->>'sense_id' = ?", id.to_s)
                .update_all([ "meta = jsonb_set(meta, '{sense_id}', to_jsonb(?::bigint))", target.id ])
      captured_terms.each do |term|
        keeper = CapturedTerm.where(user_id: term.user_id, language_id: term.language_id, sense_id: target.id)
                             .where.not(id: term.id).order(:created_at).first
        if keeper.nil? || keeper.created_at > term.created_at
          term.update!(sense_id: target.id)
          self.class.fold_term!(keeper, into: term) if keeper
        else
          self.class.fold_term!(term, into: keeper)
        end
      end
      Sense.reset_counters(target.id, :sense_examples)
      Sense.reset_counters(id, :sense_examples)
      update!(merged_into: target, merged_at: Time.current, merge_meta: meta)
    end
  end

  # descartada es la más baja: volver a capturarla la rescata, como en CaptureSearch#find_or_capture
  STATE_RANK = { "discarded" => -1, "captured" => 0, "on_list" => 1, "learned" => 2 }.freeze

  def self.fold_term!(term, into:)
    term.ai_responses.update_all(captured_term_id: into.id)
    term.flashcards.update_all(captured_term_id: into.id)
    into.update!(state: term.state) if STATE_RANK[term.state] > STATE_RANK[into.state]
    term.reload.destroy!
  end
end
