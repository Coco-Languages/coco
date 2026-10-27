# Una oración REAL donde alguien buscó esta acepción (los ejemplos que escribió la IA viven en
# Sense#data / SenseTranslation#data), con lo que ESA oración agrega al significado
# (contextual_meaning: un tiempo verbal, una ironía, una referencia cultural; nil si nada). Se
# muestran como "Otros ejemplos reales": los tuyos siempre, los de otros solo si vienen de una
# página pública (Sense#examples_for).
class SenseExample < ApplicationRecord
  belongs_to :sense, counter_cache: true
  belongs_to :user
  belongs_to :ai_response, optional: true
  # el nativo de quien la buscó: el idioma de contextual_meaning_native
  belongs_to :native_language, class_name: "Language", optional: true

  def as_json(*)
    { "sentence" => sentence, "context_url" => context_url, "created_at" => created_at }
  end
end
