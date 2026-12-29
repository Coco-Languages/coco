# El registro de una consulta al diccionario: lo que se mostró y de dónde salió. Existe con o sin
# entrada: con captured_term es un encuentro del recorrido de quien aprende (CaptureSearch); sin él,
# una consulta y nada más (buscar algo para explicárselo a un amigo).
class AiResponse < ApplicationRecord
  SOURCES = %w[generated recycled sense].freeze

  belongs_to :captured_term, optional: true
  belongs_to :user, optional: true
  belongs_to :language, optional: true
  belongs_to :native_language, class_name: "Language", optional: true
  belongs_to :origin_response, class_name: "AiResponse", optional: true
  belongs_to :content, optional: true # el contenido de Consumir donde se tocó la palabra (si salió de ahí)

  validates :source, inclusion: { in: SOURCES }
  before_validation :inherit_from_entry, on: :create
  before_save :keep_only_origin

  # Las búsquedas que cuentan: ni las preguntas de seguimiento (question) ni las que se rechazaron y solo
  # quedan para su carta (rejected_at). Lo que lea "las búsquedas" parte de aquí o, con una entrada ya
  # cargada, de CapturedTerm#searches.
  scope :searches, -> { where(question: nil, rejected_at: nil) }

  def search?
    question.nil? && rejected_at.nil?
  end

  # La respuesta que escribió este contenido (de ahí salen su modelo y su versión del prompt), o nil
  # si no se sabe.
  def origin
    source == "generated" ? self : origin_response
  end

  # La respuesta para mostrar HOY (coco-hq/docs/definiciones-vivas.md): lo del diccionario se lee de la
  # acepción, así una corrección llega a la página de la palabra, a las cartas nuevas y a las pistas; lo
  # de este encuentro (la unidad en tu oración, la traducción de la forma, la nota «En esta oración»)
  # sale de esta fila. Sin acepción, o sin traducción a su nativo, la copia tal cual. response_json queda
  # como registro de lo que se mostró ese día: solo lo leen /admin/busquedas y los links compartidos.
  #
  # Para una lista, precarga CapturedTerm::WITH_ANSWERS: así no hay consultas por fila.
  #
  # corrected: false = sin las correcciones a este encuentro. Así se guarda la copia de una fila que lo
  # recicla: hereda corrections aparte, y deshacer una llega también a ella (SenseCorrection.undo!).
  def answer(corrected: true)
    shown = corrected ? encounter : response_json
    live = dictionary_sense&.data_for(meta["searched_term"], native_language_id)
    return shown if live.nil?

    live["meaning"].each { |version, part| part["contextual_meaning"] = shown.dig("meaning", version, "contextual_meaning") }
    shown.merge(live.slice(*Sense::ANSWER_FIELDS))
  end

  # Lo que la IA interpretó de este encuentro se puede corregir (corrections, SenseCorrection); el
  # encuentro (la oración, la fuente, lo buscado: meta) y la copia de lo que se mostró, no.
  ENCOUNTER_FIELDS = %w[analyzed_unit form_translation contextual_meaning contextual_meaning_native].freeze
  NATIVE_ENCOUNTER_FIELDS = %w[form_translation contextual_meaning_native].freeze

  # De una respuesta, lo que es del encuentro.
  def self.encounter_fields(answer)
    answer.slice("analyzed_unit", "form_translation").merge(
      "contextual_meaning" => answer.dig("meaning", "target_language_version", "contextual_meaning"),
      "contextual_meaning_native" => answer.dig("meaning", "native_language_version", "contextual_meaning"))
  end

  # Las correcciones que hereda quien recicla este encuentro. En otro idioma nativo, solo las del idioma meta.
  def corrections_for(native_language)
    return corrections if native_language_id == native_language&.id

    corrections.map { |correction| correction.merge("fields" => correction["fields"].except(*NATIVE_ENCOUNTER_FIELDS)) }
               .reject { |correction| correction["fields"].empty? }
  end

  # La copia con esas correcciones.
  def encounter
    fields = corrections.map { |correction| correction["fields"] }.reduce({}, :merge)
    return response_json if fields.empty?

    copy = response_json.deep_dup.merge(fields.slice("analyzed_unit", "form_translation"))
    { "contextual_meaning" => "target_language_version", "contextual_meaning_native" => "native_language_version" }.each do |field, version|
      copy["meaning"][version]["contextual_meaning"] = fields[field] if fields.key?(field) && copy.dig("meaning", version)
    end
    copy
  end

  # Tu oración de «¿cómo digo?» con sus erratas corregidas, si la IA las corrigió (SentenceFix): la de la
  # carta. En las demás búsquedas, y en las de antes del 29/12/2026, la oración tal cual.
  def sentence_fix
    SentenceFix.new(meta.to_h["context_sentence"], response_json)
  end

  # «¿No es este sentido?» aplica: la acepción la eligió el selector, no nació con esta respuesta.
  # reused_sense = sin llamada completa; existing_sense = con ella (se cuentan aparte: SearchStats, SearchTrace).
  def rejectable?
    meta["reused_sense"] == true || meta["existing_sense"] == true
  end

  # Lo que tardó en verse en pantalla, medido en el cliente desde que se envió la búsqueda (AiResponse
  # .meta, en segundos): client_first_useful_seconds (gloss, la frase de tu oración o la primera opción),
  # client_complete_seconds (la respuesta entera) y client_surface. Solo la primera vez y recién creada:
  # repetir una búsqueda reusa la fila, y ese tiempo no es el suyo. Se une en SQL porque
  # SenseDedupeJob puede estar cambiando meta a la vez.
  CLIENT_SURFACES = %w[web popover popup].freeze

  def record_client_timing(first_useful:, complete:, surface:)
    return if meta.key?("client_complete_seconds") || created_at < 2.minutes.ago || CLIENT_SURFACES.exclude?(surface)

    first_useful, complete = [ first_useful, complete ].map { |s| s.to_f.round(2) if s.to_f.between?(0.001, 120) }
    return if complete.nil?

    timing = { client_first_useful_seconds: first_useful, client_complete_seconds: complete, client_surface: surface }.compact
    AiResponse.where(id: id).update_all([ "meta = meta || ?::jsonb", timing.to_json ])
  end

  private

  # La acepción de esta respuesta: la de su entrada (casi siempre la misma, y suele venir precargada)
  def dictionary_sense
    id = meta.to_h["sense_id"]
    return nil if id.nil?

    captured_term&.sense_id == id ? captured_term.sense : Sense.find_by(id: id)
  end

  def inherit_from_entry
    self.user_id ||= captured_term&.user_id
    self.language_id ||= captured_term&.language_id
  end

  # De la página, solo el dominio (Sense.public_origin), venga de donde venga la búsqueda.
  def keep_only_origin
    return unless meta.is_a?(Hash) && meta.key?("context_url")

    self.meta = meta.merge("context_url" => Sense.public_origin(meta["context_url"])).compact
  end

  # question nil = la definición inicial generada al buscar.
  # question presente = pregunta de follow-up del usuario sobre esa definición.
  # response_json = lo que se mostró ese día (para mostrarla hoy, #answer): salida estructurada del AI Dictionary (ver AiDictionary::OUTPUT_SCHEMA).
  # meta = metadata operacional: model, prompt (la versión, PROMPT_FINGERPRINT), stop_reason, seconds y
  #   usage, y la traza del camino (picker_*, translator_*, recycled_from, origin_model/origin_prompt...). Va aparte de
  #   response_json a propósito: esa columna es el contrato de contenido que renderiza la UI.
end
