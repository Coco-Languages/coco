# La carta guarda su propia oración y el contenido de donde salió (Opción A, Michael, 23/12/2026):
# una entrada puede tener varias búsquedas con oraciones distintas, y cada carta es de una.
# Nació como 20261224000001 (chocó con CreateInvitations, coco#82) y después fue 20261224000003 (chocó con
# coco#100). Ahora lleva la hora real; una base que ya la corrió con cualquiera de los números viejos no la
# vuelve a aplicar (si las columnas ya están, no hace nada).
class AddContextAndContentToFlashcards < ActiveRecord::Migration[8.0]
  def up
    return if column_exists?(:flashcards, :context)

    add_column :flashcards, :context, :text,
               comment: "La oración de la búsqueda de donde salió la carta (la respuesta que se veía al crearla). nil = sin oración: no se toma la de la entrada (Michael, 23/12/2026). Las cartas de antes del 24/12/2026 se rellenaron con la oración de su entrada"
    add_reference :flashcards, :content, foreign_key: { on_delete: :nullify },
                  comment: "El contenido de Consumir de donde salió la búsqueda de la carta (ai_responses.content_id de esa respuesta, ya validado como de tu biblioteca). nil = de otra parte"

    # Las cartas de hoy no saben de qué búsqueda salieron: se quedan con la oración de su entrada
    execute <<~SQL
      UPDATE flashcards SET context = captured_terms.context
      FROM captured_terms
      WHERE flashcards.captured_term_id = captured_terms.id AND flashcards.context IS NULL
    SQL
  end

  def down
    remove_reference :flashcards, :content, foreign_key: true
    remove_column :flashcards, :context
  end
end
