# La relación de una persona con un Content: está en su biblioteca, y lo consume (input) o lo produjo
# (output). Compartir un contenido = otra fila para otra persona (Michael, 23/12/2026). Lo privado de quien
# escribe (borradores, correcciones, feedback) irá aquí, no en el contenido. Un contenido que ya no está
# en la biblioteca de nadie se borra con la última fila.
class UserContent < ApplicationRecord
  KINDS = %w[input output].freeze

  belongs_to :user
  belongs_to :content

  validates :kind, inclusion: { in: KINDS }
  validates :content_id, uniqueness: { scope: :user_id }

  after_destroy :destroy_orphaned_content

  private

  def destroy_orphaned_content
    content.destroy unless UserContent.exists?(content_id: content_id)
  end
end
