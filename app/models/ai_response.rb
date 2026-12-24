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

  # La respuesta que escribió este contenido (de ahí salen su modelo y su versión del prompt), o nil
  # si no se sabe.
  def origin
    source == "generated" ? self : origin_response
  end

  private

  def inherit_from_entry
    self.user_id ||= captured_term&.user_id
    self.language_id ||= captured_term&.language_id
  end

  # question nil = la definición inicial generada al buscar.
  # question presente = pregunta de follow-up del usuario sobre esa definición.
  # response_json = salida estructurada del AI Dictionary (ver coco-hq/docs/AI_DICTIONARY_PROMPT.md).
  # meta = metadata operacional: model, prompt (la versión, PROMPT_FINGERPRINT), stop_reason, seconds y
  #   usage, y la traza del camino (picker_*, translator_*, recycled_from, origin_model/origin_prompt...). Va aparte de
  #   response_json a propósito: esa columna es el contrato de contenido que renderiza la UI.
end
