# Una acepción para un idioma nativo: la respuesta completa del AI Dictionary para ese nativo (gloss
# traducido, versión nativa, traducción de los ejemplos, transparencia). Ver Sense.
class SenseTranslation < ApplicationRecord
  belongs_to :sense
  belongs_to :native_language, class_name: "Language", optional: true
end
