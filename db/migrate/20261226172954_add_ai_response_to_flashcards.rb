# Cada carta sabe de qué búsqueda salió, y una búsqueda rechazada con carta se conserva para ella
# (coco-hq, git show 203aa58:docs/auditoria-diccionario.md, B2-B5).
class AddAiResponseToFlashcards < ActiveRecord::Migration[8.1]
  def up
    add_reference :flashcards, :ai_response, foreign_key: { on_delete: :nullify },
                  comment: "La búsqueda exacta de donde salió la carta: de ella leen las pistas, la región y «Ver más». nil = no se sabe (cartas de antes del 26/12/2026 cuya entrada tenía varias búsquedas) o carta propia; no se adivina"
    add_column :ai_responses, :rejected_at, :datetime,
               comment: "Cuándo quien aprende dijo «¿No es este sentido?». Solo queda si una carta salió de ella; para todo lo demás es como si se hubiera borrado (AiResponse.searches). nil = no rechazada"
    add_index :ai_responses, "((meta ->> 'sentence_key'::text))", name: "index_ai_responses_on_sentence_key"
    add_index :ai_responses, "((meta ->> 'lemma_key'::text))", name: "index_ai_responses_on_lemma_key"
    change_column_comment :reports, :ai_response_id, "La respuesta que vio; nil si no se sabe (una carta sin búsqueda conocida) o se borró"
    change_column_comment :senses, :merge_meta, "Por qué se fusionó: model, choice (1 = primer candidato), candidates (ids comparados) y, tras un '¿No es este sentido?', rejected_id y sentence. folded_terms = { id de la entrada que desapareció => la que quedó }, para una pantalla abierta con el id viejo (CapturedTerm.find_surviving)"

    # las cartas cuya entrada tiene UNA búsqueda: solo pudo salir de esa. Con varias se queda nil
    execute(<<~SQL)
      UPDATE flashcards SET ai_response_id = only_search.id
      FROM (SELECT captured_term_id, min(id) AS id FROM ai_responses WHERE question IS NULL
            GROUP BY captured_term_id HAVING count(*) = 1) AS only_search
      WHERE only_search.captured_term_id = flashcards.captured_term_id
    SQL
  end

  def down
    remove_index :ai_responses, name: "index_ai_responses_on_lemma_key"
    remove_index :ai_responses, name: "index_ai_responses_on_sentence_key"
    remove_column :ai_responses, :rejected_at
    remove_reference :flashcards, :ai_response, foreign_key: true
  end
end
