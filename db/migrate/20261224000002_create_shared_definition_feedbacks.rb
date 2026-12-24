class CreateSharedDefinitionFeedbacks < ActiveRecord::Migration[8.1]
  def change
    create_table :shared_definition_feedbacks, comment: "Lo que dijo quien recibió una definición compartida: ¿le quedó clara? Sin cuenta. Para mejorar las instrucciones del diccionario (por ahora se mira en la consola)" do |t|
      t.references :shared_definition, null: false, foreign_key: { on_delete: :cascade }, comment: "La definición exacta que vio (copia congelada)"
      t.boolean :helpful, null: false, comment: "true = 👍 sí le quedó claro; false = 👎 no del todo"
      t.text :note, comment: "Solo con 👎, opcional: qué parte no le quedó clara, en sus palabras"
      t.references :user, foreign_key: { on_delete: :nullify }, comment: "Quien opinó si tenía sesión; casi siempre nil (no hace falta cuenta)"
      t.timestamps
    end
  end
end
