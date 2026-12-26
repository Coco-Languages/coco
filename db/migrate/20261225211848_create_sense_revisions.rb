# Corregir una acepción sin perder lo que decía (coco-hq/docs/definiciones-vivas.md). Lo escribe SenseCorrection.
class CreateSenseRevisions < ActiveRecord::Migration[8.1]
  def change
    create_table :sense_revisions, comment: "Cada corrección publicada de una acepción, o su deshacer: qué decía, qué dice y qué cartas y entradas cambiaron. Solo se agrega, nunca se edita" do |t|
      t.references :sense, null: false, foreign_key: true, comment: "La acepción corregida"
      t.references :undoes, foreign_key: { to_table: :sense_revisions }, index: { unique: true }, comment: "Si esta fila deshace otra, cuál; nil = una corrección"
      t.text :reason, null: false, comment: "Por qué se corrigió"
      t.jsonb :before, null: false, comment: "Lo que decía: data (senses.data) y translations ({ id del idioma nativo => sense_translations.data })"
      t.jsonb :after, null: false, comment: "Lo que pasó a decir, con la misma forma que before"
      t.jsonb :cards, null: false, default: [], comment: "Las cartas que cambiaron: [{ id, before: [frente, dorso], after: [frente, dorso] }]. Una editada por su dueño nunca está"
      t.jsonb :entries, null: false, default: [], comment: "Las entradas cuyo gloss de la lista cambió: [{ id, before, after }]"
      t.datetime :created_at, null: false
    end
    add_column :ai_responses, :corrections, :jsonb, null: false, default: [],
               comment: "Correcciones a lo que la IA interpretó de ESTE encuentro (la nota «En esta oración», la traducción de la forma, la unidad): [{ revision_id, fields }]; manda la última. response_json queda como se mostró. Vive aquí, y no en sense_revisions, porque habla de la oración de una persona: se borra con su búsqueda"
    change_column_comment :flashcards, :front, from: "Texto propio de la carta: no cambia si la acepción se fusiona o reescribe",
                                               to: "Texto propio de la carta. Solo lo cambian su dueño, o una corrección publicada de su acepción si nadie lo había editado (SenseCorrection)"
    change_column_comment :flashcards, :back, from: "Texto propio de la carta: no cambia si la acepción se fusiona o reescribe",
                                              to: "Texto propio de la carta. Solo lo cambian su dueño, o una corrección publicada de su acepción si nadie lo había editado (SenseCorrection)"
  end
end
