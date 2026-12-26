# Una corrección publicada de una acepción (SenseCorrection), o su deshacer: qué decía, qué dice y a
# qué cartas y entradas llegó. Es historia: solo se agrega.
class SenseRevision < ApplicationRecord
  belongs_to :sense
  belongs_to :undoes, class_name: "SenseRevision", optional: true
  has_one :undone_by, class_name: "SenseRevision", foreign_key: :undoes_id, inverse_of: :undoes, dependent: :restrict_with_error

  validates :reason, presence: true

  def readonly?
    persisted?
  end
end
