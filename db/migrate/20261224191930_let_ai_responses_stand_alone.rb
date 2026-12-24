# Consultar el diccionario ya no obliga a capturar (Michael, 2026-12-24): la AiResponse existe sin
# entrada y sabe por sí sola quién preguntó, en qué idiomas y de dónde salió el contenido.
#
# Era 20261224000003, el mismo número que la migración de la carta de coco#99: con la hora real ya no
# chocan. Si una base corrió esta con el número viejo, aquí no hace nada (ya tiene ai_responses.source).
class LetAiResponsesStandAlone < ActiveRecord::Migration[8.1]
  def up
    return if column_exists?(:ai_responses, :source)

    change_column_null :ai_responses, :captured_term_id, true
    change_column_comment :ai_responses, :captured_term_id, "La entrada de quien buscó, si la búsqueda es parte de su recorrido (CaptureSearch); nil = solo una consulta (p. ej. para compartir con un amigo). Borrar la entrada borra sus respuestas"
    add_reference :ai_responses, :user, foreign_key: { on_delete: :cascade }, comment: "Quien consultó; nil = anónimo (hoy no hay consultas anónimas). Borrar al usuario borra sus consultas, que llevan sus oraciones (meta.context_sentence)"
    add_reference :ai_responses, :language, foreign_key: true, comment: "El idioma de la palabra (el meta de la consulta)"
    add_reference :ai_responses, :native_language, foreign_key: { to_table: :languages }, comment: "El idioma en que se explicó"
    add_column :ai_responses, :source, :string, null: false, default: "generated",
               comment: "De dónde salió lo mostrado: generated = llamada completa a la IA; recycled = copia de otra respuesta con la misma llave o el mismo lema; sense = armada de una acepción guardada (con SenseTranslator si faltaba la traducción)"
    add_reference :ai_responses, :origin_response, foreign_key: { to_table: :ai_responses, on_delete: :nullify },
                  comment: "La generated que escribió este contenido (recycled: la raíz de la cadena; sense: la que dio la acepción). nil en las generated, que son su propio origen, o si no se sabe"
    add_index :ai_responses, "(meta->>'sense_id')", name: "index_ai_responses_on_meta_sense_id"
    change_column_comment :ai_responses, :meta, "Traza de la búsqueda: modelo, prompt (versión de las instrucciones, PROMPT_FINGERPRINT), segundos y tokens de cada llamada, camino (recycled_from, reused_sense, picker_*, translator_*, late_picker_*), sense_id, lookup_key, lo buscado y su oración. Ver SearchTrace"

    execute <<~SQL
      UPDATE ai_responses r SET user_id = t.user_id, language_id = t.language_id
      FROM captured_terms t WHERE t.id = r.captured_term_id
    SQL
    execute <<~SQL
      UPDATE ai_responses r SET native_language_id = l.id
      FROM languages l WHERE r.meta->>'native_language_id' ~ '^[0-9]+$' AND l.id = (r.meta->>'native_language_id')::bigint
    SQL
    execute <<~SQL
      UPDATE ai_responses SET source = CASE WHEN meta ? 'reused_sense' THEN 'sense'
                                            WHEN meta ? 'recycled_from' THEN 'recycled' ELSE 'generated' END
      WHERE question IS NULL
    SQL
    # recycled: seguir recycled_from hasta la que se generó (si la cadena no se cortó)
    execute <<~SQL
      WITH RECURSIVE chain AS (
        SELECT id AS start_id, (meta->>'recycled_from')::bigint AS next_id, 1 AS depth
        FROM ai_responses WHERE source = 'recycled' AND meta->>'recycled_from' ~ '^[0-9]+$'
        UNION ALL
        SELECT c.start_id, (r.meta->>'recycled_from')::bigint, c.depth + 1
        FROM chain c JOIN ai_responses r ON r.id = c.next_id
        WHERE r.source = 'recycled' AND r.meta->>'recycled_from' ~ '^[0-9]+$' AND c.depth < 50
      )
      UPDATE ai_responses r SET origin_response_id = o.id
      FROM chain c JOIN ai_responses o ON o.id = c.next_id AND o.source = 'generated'
      WHERE r.id = c.start_id
    SQL
    # sense: la generated con la que nació la acepción (Sense#origin_response)
    execute <<~SQL
      UPDATE ai_responses r SET origin_response_id = o.id
      FROM (SELECT DISTINCT ON (s.id) s.id AS sense_id, g.id FROM senses s
            JOIN ai_responses g ON g.source = 'generated' AND g.meta->>'sense_id' = s.id::text
                                AND g.created_at BETWEEN s.created_at AND s.created_at + interval '10 seconds'
            ORDER BY s.id, g.created_at, g.id) o
      WHERE r.source = 'sense' AND r.meta->>'sense_id' = o.sense_id::text
    SQL
    # el prompt de las viejas no se guardó: solo se copia el modelo
    execute <<~SQL
      UPDATE ai_responses r SET meta = r.meta || jsonb_build_object('origin_model', o.meta->'model')
      FROM ai_responses o WHERE o.id = r.origin_response_id AND o.meta ? 'model'
    SQL
  end

  # Sin vuelta atrás a propósito: el esquema de antes no admite una consulta sin entrada, así que volver
  # tendría que borrarlas (y con ellas, de qué consulta salió cada definición compartida).
  def down
    raise ActiveRecord::IrreversibleMigration, <<~MESSAGE
      Volver atrás borraría las consultas sin entrada (ai_responses con captured_term_id nil).
      Para deshacer algo, una migración nueva hacia adelante; para recuperar datos, un respaldo de Railway.
    MESSAGE
  end
end
