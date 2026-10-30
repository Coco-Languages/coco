class CreateReports < ActiveRecord::Migration[8.1]
  def change
    create_table :reports, comment: "\"Algo raro\": un usuario marca una respuesta o una carta que está mal. Las lee /admin/busquedas" do |t|
      t.references :user, null: false, foreign_key: true
      t.references :captured_term, foreign_key: { on_delete: :nullify }, comment: "La entrada reportada (o la de la carta); nil si se borró"
      t.references :flashcard, foreign_key: { on_delete: :nullify }, comment: "La carta reportada desde el estudio; nil si se reportó la respuesta"
      t.references :ai_response, foreign_key: { on_delete: :nullify }, comment: "La respuesta que vio (la última de la entrada al reportar)"
      t.string :source, null: false, comment: "Desde dónde: term (página del término), card (estudio) o extension (popover)"
      t.text :note, comment: "Lo que escribió el usuario; opcional"
      t.jsonb :snapshot, null: false, default: {},
                         comment: "Lo que vio al reportar (entrada, gloss, carta): las cartas se editan y las acepciones se fusionan"
      t.datetime :resolved_at, comment: "Cuándo se revisó; nil = pendiente"
      t.timestamps
    end
  end
end
