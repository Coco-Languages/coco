class AddContentToAiResponses < ActiveRecord::Migration[8.0]
  def change
    add_reference :ai_responses, :content, foreign_key: { on_delete: :nullify },
                  comment: "El contenido de Consumir donde tocaste la palabra, si la búsqueda salió de ahí (solo uno de tu biblioteca). nil = búsqueda suelta, extensión o Atajo. Una búsqueda idéntica que reusa la fila guarda el de la primera vez (Michael, 23/12/2026)"
  end
end
