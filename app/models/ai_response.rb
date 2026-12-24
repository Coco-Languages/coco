class AiResponse < ApplicationRecord
  belongs_to :captured_term
  belongs_to :content, optional: true # el contenido de Consumir donde se tocó la palabra (si salió de ahí)

  before_save :keep_only_origin

  # question nil = la definición inicial generada al capturar el término.
  # question presente = pregunta de follow-up del usuario sobre esa definición.
  # response_json = salida estructurada del AI Dictionary (ver coco-hq/docs/AI_DICTIONARY_PROMPT.md).
  # meta = metadata operacional de la llamada: model, stop_reason, seconds y usage
  #   (input/output/cache_creation/cache_read tokens). Va aparte de response_json a propósito:
  #   esa columna es el contrato de contenido que renderiza la UI.

  private

  # De la página, solo el dominio (Sense.public_origin), venga de donde venga la búsqueda.
  def keep_only_origin
    return unless meta.is_a?(Hash) && meta.key?("context_url")

    self.meta = meta.merge("context_url" => Sense.public_origin(meta["context_url"])).compact
  end
end
