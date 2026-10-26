# Una oración real donde alguien buscó una acepción. Ver Sense.
class SenseExample < ApplicationRecord
  belongs_to :sense, counter_cache: true
  belongs_to :user
  belongs_to :ai_response, optional: true

  def as_json(*)
    { "sentence" => sentence, "context_url" => context_url, "created_at" => created_at }
  end
end
