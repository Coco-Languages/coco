class CreateInvitations < ActiveRecord::Migration[8.1]
  def change
    create_table :invitations, comment: "Una invitación a Coco para una sola persona: registrarse sin INVITE_CODE. Por ahora solo la crea un admin desde la vista previa de una definición compartida" do |t|
      t.string :token, null: false, index: { unique: true }, comment: "La parte secreta del link (?i=token, has_secure_token). Independiente del token de la definición: la misma definición puede ir a cinco amigos e invitar solo a dos"
      t.references :created_by, null: false, foreign_key: { to_table: :users }, comment: "Quien invitó (hoy, un admin de ADMIN_EMAILS)"
      t.references :shared_definition, foreign_key: { on_delete: :nullify }, comment: "La definición compartida con la que viaja la invitación; nil = invitación suelta (todavía no se crean)"
      t.references :redeemed_by, foreign_key: { to_table: :users, on_delete: :nullify }, comment: "Quien se registró con ella. Solo un registro exitoso la gasta (abrir el link o la vista previa de WhatsApp no)"
      t.datetime :redeemed_at, comment: "Cuándo se usó; nil = sigue abierta. Se marca con un UPDATE ... WHERE redeemed_at IS NULL (atómico: dos registros a la vez, solo uno entra)"
      t.timestamps
    end
  end
end
