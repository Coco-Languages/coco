# ¿Le quedó clara la definición a quien la recibió? 👍 / 👎 y, con 👎, qué parte no (opcional). Sin
# cuenta. Por ahora se mira en la consola:
#   SharedDefinitionFeedback.where(helpful: false).includes(:shared_definition).last(20)
class SharedDefinitionFeedback < ApplicationRecord
  belongs_to :shared_definition
  belongs_to :user, optional: true

  validates :helpful, inclusion: { in: [ true, false ] }
  validates :note, length: { maximum: 2000 }
end
