# La migración de la oración y el contenido de la carta (coco#99) nació como 20261224000001, el mismo
# número que CreateInvitations (coco#82). Una base que corrió la de #99 con ese número antes de recibir
# #82 tiene 20261224000001 en schema_migrations, así que Rails cree que CreateInvitations ya corrió y
# nunca crea `invitations` (revisión de Michael a coco#99, 24/12/2026). Aquí se crea si falta, igual que
# CreateInvitations; en cualquier otra base no hace nada. Las columnas de la carta las cubre
# 20261224191910, que no hace nada si ya están. (Esta fue 20261224000005, que chocaba con coco#102.)
#
# Y el comentario de flashcards.content_id, que decía cómo se decidía antes.
class RepairCardContextMigrationCollision < ActiveRecord::Migration[8.1]
  def up
    unless table_exists?(:invitations)
      create_table :invitations, comment: "Una invitación a Coco para una sola persona: registrarse sin INVITE_CODE. Por ahora solo la crea un admin desde la vista previa de una definición compartida" do |t|
        t.string :token, null: false, index: { unique: true }, comment: "La parte secreta del link (?i=token, has_secure_token). Independiente del token de la definición: la misma definición puede ir a cinco amigos e invitar solo a dos"
        t.references :created_by, null: false, foreign_key: { to_table: :users }, comment: "Quien invitó (hoy, un admin de ADMIN_EMAILS)"
        t.references :shared_definition, foreign_key: { on_delete: :nullify }, comment: "La definición compartida con la que viaja la invitación; nil = invitación suelta (todavía no se crean)"
        t.references :redeemed_by, foreign_key: { to_table: :users, on_delete: :nullify }, comment: "Quien se registró con ella. Solo un registro exitoso la gasta (abrir el link o la vista previa de WhatsApp no)"
        t.datetime :redeemed_at, comment: "Cuándo se usó; nil = sigue abierta. Se marca con un UPDATE ... WHERE redeemed_at IS NULL (atómico: dos registros a la vez, solo uno entra)"
        t.timestamps
      end
    end

    change_column_comment :flashcards, :content_id,
                          "El contenido de Consumir de donde salió la carta. Si venías de buscar, el de ESA búsqueda (el contenido que viajó con la búsqueda hasta la carta; vacío = de ninguno), aunque la respuesta la haya reusado de otro texto; desde la lista, el de la respuesta (ai_responses.content_id). Siempre uno de tu biblioteca y tu idioma; nil = de otra parte (revisión de Michael a coco#99)"
  end

  def down
    # no deshace nada: la tabla es de CreateInvitations, y el comentario anterior era inexacto
  end
end
