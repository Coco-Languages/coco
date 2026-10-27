# Una oración REAL donde alguien buscó esta acepción (los ejemplos que escribió la IA viven dentro
# de la respuesta, en Sense#data / SenseTranslation#data). Se muestran como "Otros ejemplos
# reales": los tuyos siempre, los de otros solo si vienen de una página pública (Sense#examples_for).
class SenseExample < ApplicationRecord
  belongs_to :sense, counter_cache: true
  belongs_to :user
  belongs_to :ai_response, optional: true

  def as_json(*)
    { "sentence" => sentence, "context_url" => context_url, "created_at" => created_at }
  end
end
