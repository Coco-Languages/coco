# Una acepción del diccionario de Coco: un lema ("banco", "correr", "qué onda") con UN sentido, más
# las oraciones reales donde alguien lo buscó (sense_examples). Es global: la respuesta no depende
# de quién pregunta. La crea la primera búsqueda que no encuentra acepción (ver SensePicker).
#
# Una sola acepción por idioma meta, para todos los nativos. Cada dato vive en un solo lugar:
#   - `data` (aquí): solo lo que está en idioma meta: seña corta, significado, el sentido más común,
#     frecuencia, ejemplos, banda, registro, región (Sense.target_part).
#   - SenseTranslation#data: solo lo de un nativo: gloss, significado y sentido más común traducidos,
#     traducción de los ejemplos (Sense.native_part, la misma forma que devuelve SenseTranslator).
#   - SenseExample: la oración real y lo que ESA oración agrega (contextual_meaning).
#   - ai_responses: la respuesta tal como se mostró, como registro.
# La respuesta para mostrar se arma de las dos primeras (#data_for), con la forma de siempre.
#
# "gloss" (short_gloss en data) = el resumen de una línea junto al término: disambiguator (seña
# corta en idioma meta, "transportar a otro lugar") + translation (equivalente en tu nativo,
# "carry, take"). El disambiguator es de la acepción; la translation, de cada traducción.
class Sense < ApplicationRecord
  belongs_to :language
  belongs_to :lemma
  has_many :translations, class_name: "SenseTranslation", dependent: :delete_all
  before_update -> { translations.destroy_all }, if: -> { self.class.canonical_text(data) != self.class.canonical_text(data_was) }
  has_many :sense_examples, dependent: :delete_all
  has_many :captured_terms, dependent: :nullify
  has_many :revisions, class_name: "SenseRevision", dependent: :restrict_with_error
  # fusionada en otra (merge_into!): queda como historia, nunca se vuelve a elegir
  belongs_to :merged_into, class_name: "Sense", optional: true

  scope :live, -> { where(merged_into_id: nil) }

  # Lo que sí depende de la oración: vive en el ejemplo (SenseExample) y en ai_responses, nunca en
  # la acepción ni en sus traducciones. base_meaning es de la acepción.
  CONTEXT_FIELDS = %w[contextual_meaning].freeze

  # Lo que una respuesta lee en vivo de su acepción (AiResponse#answer). El resto (la unidad, la
  # traducción de la forma) es de cada búsqueda.
  ANSWER_FIELDS = %w[lemma frequency_level register region understood_by short_gloss meaning].freeze

  # Sitios donde lo que se lee es privado (correo, chats, documentos, IAs, cuentas, el propio Coco):
  # de ahí no se guarda ni el dominio, y una oración capturada ahí nunca se le muestra a otro usuario.
  # Espejo en coco-extension/content.js (PRIVATE_HOSTS): lo que cambie aquí cambia allá.
  PRIVATE_HOSTS = /(\A|\.)((mail|webmail|accounts?|login|app|platform|admin|dashboard|intranet)\.|
                    (docs|drive|calendar|chat|keep|meet|gemini)\.google|outlook\.(live|office)|office|
                    teams\.microsoft|copilot\.microsoft|icloud|proton|whatsapp|messenger|facebook|instagram|
                    discord|slack|telegram|signal|linkedin|notion|chatgpt|claude|perplexity|excalidraw|codeshare|
                    fiverr|upwork|mycoco|localhost|vercel\.app|railway\.app)\b/x

  delegate :text, to: :lemma, prefix: true

  # Las acepciones guardadas de los lemas posibles de la palabra buscada (ver Lemma.possible_for):
  # "corriste" → las de "correr"; "onda" → "onda", "qué onda", "buena onda". Son pocas (casi
  # siempre <10), así que van todas al selector: cortar dejaría fuera la buena y nacería un
  # duplicado (Michael, 2026-10-30). MAX_CANDIDATES es solo un tope de seguridad para casos
  # patológicos; si se toca, primero las del lema mismo, después las locuciones.
  MAX_CANDIDATES = 50

  # Si se seleccionaron varias palabras, primero las expresiones que cubren más de ellas ("jotted
  # down" → "jot down"). Si alguna cubre dos o más, solo van esas: ni "down" sola ni otra expresión
  # que solo comparte "down" es lo que se buscó, y ofrecerlas le da al selector formas de equivocarse
  # (Michael, 2026-12-25). Lo que se queda fuera lo ve el selector tardío si la IA dice ese lema.
  def self.candidates_for(word, language:, context: nil, limit: MAX_CANDIDATES)
    lemmas = Lemma.possible_for(word, language: language, context: context, each_word: true)
    found = live.joins(:lemma).preload(:lemma).where(lemma_id: lemmas.select(:id))
                .order(Arel.sql("lemmas.key LIKE '% %'"), sense_examples_count: :desc, id: :asc)
    return found.limit(limit) if Lemma.selected_words(word).empty?

    selected = Lemma.words_in(word, language)
    # cada palabra distinta una vez: "over and over" con "over budget" cubre una, no dos (Michael, revisión de coco#115)
    covered = found.to_h { |sense| [ sense, Lemma.words_of(sense.lemma.key).map { |w| Lemma.fold(w) }.uniq.count { |w| selected.include?(w) } ] }
    expressions, words = found.partition { |sense| sense.lemma.locution? }
    matching = expressions.select { |sense| covered[sense] >= 2 }
    expressions, words = matching, [] if matching.any?
    (expressions.sort_by.with_index { |sense, i| [ -covered[sense], i ] } + words).first(limit)
  end

  # Una respuesta del AI Dictionary → acepción nueva de ese lema, ya traducida a ese nativo.
  def self.record!(data:, lemma:, native_language:)
    transaction do
      sense = create!(language_id: lemma.language_id, lemma: lemma, data: target_part(data))
      sense.translate!(native_language, native_part(data), of: target_part(data))
      sense
    end
  end

  # De una respuesta completa del AI Dictionary, lo que está en idioma meta (es de la acepción, igual
  # para todos los nativos). Sin contextual_meaning (es de la oración) ni traducciones.
  def self.target_part(answer)
    target = answer.dig("meaning", "target_language_version") || {}
    { "frequency_level" => answer["frequency_level"], "register" => answer["register"], "region" => answer["region"],
      "understood_by" => answer["understood_by"],
      "short_gloss" => { "disambiguator" => answer.dig("short_gloss", "disambiguator") },
      "meaning" => { "target_language_version" => {
        "primary_meaning" => target["primary_meaning"], "base_meaning" => target["base_meaning"],
        "base_connection" => target["base_connection"],
        "commonality" => target["commonality"],
        "example_sentences" => Array(target["example_sentences"]).map { |example| { "sentence" => example["sentence"] } },
        "usage_note" => target["usage_note"].to_s
      } } }
  end

  # De una respuesta completa, lo que depende del nativo. Misma forma que la salida de SenseTranslator.
  def self.native_part(answer)
    native = answer.dig("meaning", "native_language_version") || {}
    { "gloss_translation" => answer.dig("short_gloss", "translation"),
      "primary_meaning" => native["primary_meaning"], "base_meaning" => native["base_meaning"],
      "base_connection" => native["base_connection"], "usage_note" => native["usage_note"].to_s,
      "example_translations" => Array(answer.dig("meaning", "target_language_version", "example_sentences")).map { |example| example["translation"] } }
  end

  # Ella misma, o la acepción en la que terminó si se fusionó.
  def surviving
    sense = self
    sense = sense.merged_into while sense.merged_into_id
    sense
  end

  # native: Language, su id o nil. Con las traducciones precargadas (una lista) no consulta.
  def translation_for(native)
    id = native.is_a?(Language) ? native.id : native
    return translations.find { |translation| translation.native_language_id == id } if translations.loaded?

    translations.find_by(native_language_id: id)
  end

  # Una traducción corresponde siempre al texto EXACTO de su acepción (Michael, 2026-12-26):
  # example_translations va por posición, así que una hecha de otro texto enseña pares falsos. La regla vive
  # aquí, no en quien llama: #translate! es la única entrada, y si el texto cambia, sus traducciones se van
  # (before_update); #rewrite! cambia las dos cosas juntas.
  class TranslationMismatch < StandardError; end

  # native_data (la forma de native_part) pasa a ser la traducción a ese nativo. of: el texto del que se
  # tradujo (un data de acepción); si no es el de esta acepción hoy, lanza. Si ya la tenía, se queda la
  # primera (como la banda: la primera medición gana). Para traducir una acepción que ya existe:
  # SenseTranslator.ensure!.
  def translate!(native_language, native_data, of:)
    with_lock do
      raise TranslationMismatch, "la traducción es de otro texto, no del de la acepción #{id}" if self.class.canonical_text(of) != self.class.canonical_text(data)
      if Array(native_data["example_translations"]).size != Array(data.dig("meaning", "target_language_version", "example_sentences")).size
        raise TranslationMismatch, "la acepción #{id} necesita una traducción por ejemplo"
      end

      # find_by antes: el índice único no frena dos nil (NULL ≠ NULL en Postgres)
      translations.find_by(native_language_id: native_language&.id) || translations.create!(native_language: native_language, data: native_data)
    end
  end

  # Cambia el texto junto con todas sus traducciones ({ native_language_id => data }): las que no vengan se
  # quitan y se vuelven a hacer cuando alguien las pida.
  def rewrite!(data:, translations:)
    transaction do
      update!(data: data)
      self.translations.destroy_all
      translations.each { |native_id, native_data| translate!(Language.find_by(id: native_id), native_data, of: data) }
    end
  end

  # Lo que una traducción traduce (la banda, el registro o la región no).
  def self.canonical_text(data)
    data.slice("short_gloss", "meaning")
  end

  # La respuesta lista para mostrar en cualquier oración (quizás con otra forma: "corre" en vez de
  # "corrió"), armada con la forma de una respuesta del AI Dictionary: la parte en idioma meta más la
  # traducción de ese nativo, con el lema, sin contextual_meaning (lo pone quien sepa de la oración),
  # y con analyzed_unit solo si es una locución que no es lo que se buscó (la UI avisa: "onda" →
  # "qué onda"). nil si todavía no está traducida a ese nativo.
  def data_for(searched, native)
    native = translation_for(native)&.data
    return nil if native.nil?

    target = data.dig("meaning", "target_language_version") || {}
    examples = Array(target["example_sentences"]).each_with_index.map do |example, i|
      { "sentence" => example["sentence"], "translation" => Array(native["example_translations"])[i] }
    end
    version = ->(source) {
      { "primary_meaning" => source["primary_meaning"], "base_meaning" => source["base_meaning"],
        "base_connection" => source["base_connection"],
        "contextual_meaning" => nil, "commonality" => target["commonality"], "example_sentences" => examples.map(&:dup),
        "usage_note" => source["usage_note"].to_s }
    }
    { "detected_case" => "target_language", "lemma" => lemma_text,
      "analyzed_unit" => (lemma_text if lemma.locution? && Lemma.key_for(searched) != lemma.key),
      "other_language_name" => nil, "frequency_level" => data["frequency_level"],
      "register" => data["register"], "region" => data["region"], "understood_by" => data["understood_by"],
      "short_gloss" => { "disambiguator" => data.dig("short_gloss", "disambiguator"), "translation" => native["gloss_translation"] },
      "translation_options" => nil, "brief_meaning" => nil,
      "meaning" => { "target_language_version" => version.(target), "native_language_version" => version.(native) } }
  end

  # Lo que lee el selector para distinguir esta acepción de las otras: solo la parte en idioma meta,
  # que es la misma para todos los nativos.
  def description
    meaning = data.dig("meaning", "target_language_version", "primary_meaning") || data["brief_meaning"]
    [ lemma_text, data.dig("short_gloss", "disambiguator"), meaning.to_s.truncate(200) ].compact_blank.join(" — ")
  end

  # contextual_meaning: lo que ESTA oración agrega (de la respuesta mostrada), en idioma meta y en
  # el nativo de quien la buscó.
  # La respuesta completa con la que nació la acepción (quién la escribió: modelo, prompt), o nil si
  # se borró. La acepción nace segundos antes que su respuesta (ver SearchTrace#new_sense?); otra
  # generated posterior con esta acepción solo cayó en ella, no la escribió.
  def origin_response
    AiResponse.where(source: "generated", created_at: created_at..(created_at + 10.seconds))
              .where("meta->>'sense_id' = ?", id.to_s).order(:created_at, :id).first
  end

  def add_example!(user:, sentence:, context_url:, ai_response:, native_language: nil)
    meaning = ai_response&.response_json.to_h["meaning"] || {}
    sense_examples.create!(user: user, sentence: sentence.presence, context_url: self.class.public_origin(context_url),
                           ai_response: ai_response, native_language: native_language,
                           contextual_meaning: meaning.dig("target_language_version", "contextual_meaning").presence,
                           contextual_meaning_native: meaning.dig("native_language_version", "contextual_meaning").presence)
  end

  # De la página donde se capturó solo se guarda el origen ("https://elpais.com"), en todas las tablas:
  # la ruta y la query pueden traer tokens o ids privados. Solo http(s) (un javascript: en un href es
  # XSS), nunca un sitio privado (PRIVATE_HOSTS) ni uno de red interna (una IP, "servidor" sin punto).
  def self.public_origin(url)
    uri = URI.parse(url.to_s.strip[%r{\A[^/]+//[^/?#]+}].to_s) # sin la ruta: un "|" en ella no es error
    return nil unless uri.is_a?(URI::HTTP) && uri.host.present?

    host = uri.host.downcase
    return nil if host.match?(PRIVATE_HOSTS) || host.exclude?(".") || host.match?(/\A[\d.]+\z/)

    "#{uri.scheme}://#{host}"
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
  # rejectable = la acepción la eligió el selector (AiResponse#rejectable?), así que "¿No es este sentido?" aplica.
  # only_sense = se rechazó y la IA dijo que no hay otra acepción que encaje en la oración.
  # response: la respuesta que se está viendo (de ella sale si se puede rechazar y qué oración no se
  # repite entre los ejemplos). Sin ella, la última de la entrada.
  def self.summary_for(term, user, response = nil)
    return nil if term.sense.nil?

    latest = response || term.searches.last
    { "id" => term.sense_id,
      "rejectable" => latest&.rejectable? || false,
      "only_sense" => latest&.meta.to_h["only_sense"] == true,
      "examples" => term.sense.examples_for(user, except: latest&.meta.to_h["context_sentence"]).map(&:as_json) }
  end

  # Fusiona esta acepción (duplicada) en `target`: ejemplos, entradas y respuestas pasan a target,
  # y esta queda como historia (merged_into, merged_at y meta: por qué se fusionó), sin borrarse.
  # Si un usuario queda con dos entradas de la misma acepción, se juntan en la más vieja (su
  # estado más avanzado gana, y sus búsquedas y cartas pasan a ella).
  def merge_into!(target, meta = {})
    raise ArgumentError, "solo se fusionan acepciones vivas" if merged_into_id || target.merged_into_id || target.id == id

    transaction do
      # las entradas que se van a juntar, antes que nada: lo que se combine es lo que dicen ahora
      CapturedTerm.where(sense_id: [ id, target.id ], user_id: captured_terms.select(:user_id)).lock_in_order!
      sense_examples.update_all(sense_id: target.id)
      # las traducciones se quedan con la duplicada: traducen SUS ejemplos, no los de target. Los
      # nativos que le falten a target los traduce SenseDedupeJob después de fusionar.
      AiResponse.where("meta->>'sense_id' = ?", id.to_s)
                .update_all([ "meta = jsonb_set(meta, '{sense_id}', to_jsonb(?::bigint))", target.id ])
      folded = {}
      captured_terms.reload.each do |term|
        keeper = CapturedTerm.where(user_id: term.user_id, language_id: term.language_id, sense_id: target.id)
                             .where.not(id: term.id).order(:created_at).first
        if keeper.nil? || keeper.created_at > term.created_at
          term.update!(sense_id: target.id)
          kept, extra = term, keeper
        else
          kept, extra = keeper, term
        end
        next if extra.nil?

        self.class.fold_term!(extra, into: kept)
        folded[extra.id] = kept.id
      end
      Sense.reset_counters(target.id, :sense_examples)
      Sense.reset_counters(id, :sense_examples)
      update!(merged_into: target, merged_at: Time.current, merge_meta: meta.merge({ "folded_terms" => folded.presence }.compact))
    end
  end

  # descartada es la más baja: volver a capturarla la rescata, como en CaptureSearch#find_or_capture
  STATE_RANK = { "discarded" => -1, "captured" => 0, "on_list" => 1, "learned" => 2 }.freeze

  def self.fold_term!(term, into:)
    term.ai_responses.update_all(captured_term_id: into.id)
    term.flashcards.update_all(captured_term_id: into.id)
    into.update!(state: term.state) if STATE_RANK[term.state] > STATE_RANK[into.state]
    into.keep_from!(term)
    term.reload.destroy!
  end
end
