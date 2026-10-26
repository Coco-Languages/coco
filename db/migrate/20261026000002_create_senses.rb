# El diccionario que crece por acepciones (coco-hq/docs/diccionario-por-acepciones.md): una
# acepción es global (no de un usuario) y acumula como ejemplos las oraciones reales donde alguien
# la buscó. Cada entrada de la lista apunta a una acepción: "banco" asiento y "banco" dinero son
# dos entradas.
class CreateSenses < ActiveRecord::Migration[8.1]
  def change
    create_table :senses do |t|
      t.references :language, null: false, foreign_key: true # el idioma meta
      t.references :native_language, foreign_key: { to_table: :languages } # el idioma de la explicación
      t.string :unit, null: false     # la unidad que se aprende: "banco", "qué onda"
      t.string :unit_key, null: false # unit normalizada en minúsculas, para buscar candidatas
      t.jsonb :data, default: {}, null: false # la respuesta del AI Dictionary que la creó
      t.integer :sense_examples_count, default: 0, null: false
      t.timestamps
      t.index %i[language_id native_language_id unit_key]
    end

    create_table :sense_examples do |t|
      t.references :sense, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.references :ai_response, foreign_key: { on_delete: :nullify }
      t.text :sentence
      t.string :context_url
      t.timestamps
    end

    add_reference :captured_terms, :sense, foreign_key: { on_delete: :nullify }
  end
end
