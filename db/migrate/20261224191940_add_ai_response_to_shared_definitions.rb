# Era 20261224000004, el mismo número que la de sample_key de coco#90: con la hora real ya no chocan. Si
# una base corrió esta con el número viejo, aquí no hace nada.
class AddAiResponseToSharedDefinitions < ActiveRecord::Migration[8.1]
  def up
    return if column_exists?(:shared_definitions, :ai_response_id)

    add_reference :shared_definitions, :ai_response, foreign_key: { on_delete: :nullify },
                  comment: "La consulta que produjo la explicación compartida: su modelo y prompt (o los de su origin_response), y si fue generated, recycled o sense. response_json sigue siendo la copia congelada"
    # las compartidas antes de separar consultar de capturar: la búsqueda de la misma palabra y oración
    # en la entrada que dejaban. La entrada no se toca: no se sabe si además la querías para ti.
    execute <<~SQL
      UPDATE shared_definitions s SET ai_response_id = (
        SELECT r.id FROM ai_responses r
        WHERE r.captured_term_id = s.captured_term_id AND r.question IS NULL
          AND r.meta->>'searched_term' = s.word AND COALESCE(r.meta->>'context_sentence', '') = COALESCE(s.context, '')
          AND r.native_language_id = s.native_language_id AND r.created_at <= s.created_at
        ORDER BY r.created_at DESC, r.id DESC LIMIT 1)
    SQL
  end

  # Sin vuelta atrás a propósito: qué consulta produjo cada definición compartida no está en otro lado.
  def down
    raise ActiveRecord::IrreversibleMigration, "Se perdería de qué consulta salió cada definición compartida."
  end
end
