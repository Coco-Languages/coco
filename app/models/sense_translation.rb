# Una acepción para un idioma nativo: la respuesta completa del AI Dictionary para ese nativo (gloss
# traducido, versión nativa, traducción de los ejemplos). Ver Sense.
class SenseTranslation < ApplicationRecord
  belongs_to :sense
  belongs_to :native_language, class_name: "Language", optional: true

  # traduce los ejemplos de SU acepción: nunca pasa a otra, y solo nace en Sense#translate!
  attr_readonly :sense_id
end
