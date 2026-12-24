# Una invitación a Coco para una sola persona: con ella se registra sin INVITE_CODE
# (RegistrationsController, ?i=token). Por ahora solo la crea un admin, marcando "Invitar también a
# mi amigo" en la vista previa de una definición compartida (Michael, 2026-12-24). Su token es
# independiente del de la definición: el link público sigue siendo solo la definición.
class Invitation < ApplicationRecord
  belongs_to :created_by, class_name: "User"
  belongs_to :shared_definition, optional: true
  belongs_to :redeemed_by, class_name: "User", optional: true

  has_secure_token :token

  scope :open, -> { where(redeemed_at: nil) }

  def open?
    redeemed_at.nil?
  end

  # Gasta la invitación, una sola vez aunque lleguen dos registros a la vez: el UPDATE con
  # "redeemed_at IS NULL" lo deja pasar a uno solo. Devuelve false si ya estaba usada.
  def redeem!(user)
    now = Time.current
    used = self.class.where(id: id, redeemed_at: nil)
                     .update_all(redeemed_by_id: user.id, redeemed_at: now, updated_at: now) == 1
    reload if used
    used
  end
end
