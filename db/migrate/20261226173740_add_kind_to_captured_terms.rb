# "pie" en «¿Qué significa?» (el del cuerpo) y "pie" en «¿Cómo digo?» (el pastel) son dos cosas que aprender:
# cada una con su entrada, su nota y su estado (Michael, 26/12/2026).
class AddKindToCapturedTerms < ActiveRecord::Migration[8.1]
  def up
    add_column :captured_terms, :kind, :integer, null: false, default: 0,
               comment: "0 meaning: qué significa, la palabra está en el idioma que aprendes (o en otro, o no se reconoció). 1 how_to_say: cómo se dice, está en tu idioma. Lo que detectó la IA (detected_case), no la pestaña donde se buscó"
    # ninguna entrada de producción mezcla los dos (26/12/2026); si alguna lo hiciera, manda su primera búsqueda
    execute(<<~SQL)
      UPDATE captured_terms SET kind = 1
      FROM (SELECT DISTINCT ON (captured_term_id) captured_term_id, response_json->>'detected_case' AS detected_case
            FROM ai_responses WHERE question IS NULL AND captured_term_id IS NOT NULL
            ORDER BY captured_term_id, created_at, id) AS first_search
      WHERE first_search.captured_term_id = captured_terms.id AND first_search.detected_case = 'native_language'
    SQL
  end

  def down
    remove_column :captured_terms, :kind
  end
end
