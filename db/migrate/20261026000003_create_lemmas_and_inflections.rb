# Las formas se ligan a su palabra base (lema) y las acepciones cuelgan del lema, no de la forma
# vista: "corrió" y "corriste" son la misma entrada de "correr". Formas y acepciones solo se
# relacionan a través del lema ("llevar" tiene muchas acepciones y una sola tabla de formas).
# Diseño: coco-hq/docs/diccionario-por-acepciones.md › "ligar las formas a su palabra base".
class CreateLemmasAndInflections < ActiveRecord::Migration[8.1]
  def up
    create_table :lemmas do |t|
      t.references :language, null: false, foreign_key: true
      t.string :text, null: false # "correr", "echar de menos"
      t.string :key, null: false  # text en minúsculas
      t.timestamps
      t.index %i[language_id key], unique: true
    end

    # forma → lema. Una forma puede tener varios: "fui" → ir y ser. Se siembra de una lista
    # (source: "list", ver LemmaList) y se completa con lo que dice la IA (source: "ai").
    create_table :inflections do |t|
      t.references :language, null: false, foreign_key: true, index: false
      t.string :form, null: false # en minúsculas
      t.references :lemma, null: false, foreign_key: { on_delete: :cascade }
      t.string :source, null: false
      t.timestamps
      t.index %i[language_id form lemma_id], unique: true
    end

    add_reference :senses, :lemma, foreign_key: true
    add_column :captured_terms, :form, :string # la forma vista ("corriste") cuando term es el lema ("correr")
    add_column :languages, :lemmas_imported_at, :datetime # la lista de formas ya se cargó (LemmaList)

    # las acepciones que ya existen: su unidad pasa a ser su lema
    execute <<~SQL
      INSERT INTO lemmas (language_id, text, key, created_at, updated_at)
      SELECT DISTINCT ON (language_id, unit_key) language_id, unit, unit_key, NOW(), NOW()
      FROM senses ORDER BY language_id, unit_key, id
      ON CONFLICT (language_id, key) DO NOTHING;
      UPDATE senses SET lemma_id = lemmas.id FROM lemmas
      WHERE lemmas.language_id = senses.language_id AND lemmas.key = senses.unit_key;
    SQL
    change_column_null :senses, :lemma_id, false
    remove_index :senses, %i[language_id native_language_id unit_key]
    remove_column :senses, :unit
    remove_column :senses, :unit_key

    # Una acepción por idioma meta, para todos los idiomas nativos: lo que depende del nativo (gloss
    # traducido, versión nativa, traducción de los ejemplos, transparencia) va en su traducción.
    # `data` de la traducción es la respuesta completa tal como la dio la IA para ese nativo.
    create_table :sense_translations do |t|
      t.references :sense, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :native_language, foreign_key: { to_table: :languages }
      t.jsonb :data, null: false, default: {}
      t.timestamps
      t.index %i[sense_id native_language_id], unique: true
    end
    execute <<~SQL
      INSERT INTO sense_translations (sense_id, native_language_id, data, created_at, updated_at)
      SELECT id, native_language_id, data, NOW(), NOW() FROM senses;
    SQL
    remove_reference :senses, :native_language, foreign_key: { to_table: :languages }
  end

  def down
    add_reference :senses, :native_language, foreign_key: { to_table: :languages }
    execute <<~SQL
      UPDATE senses SET native_language_id = t.native_language_id
      FROM (SELECT DISTINCT ON (sense_id) sense_id, native_language_id FROM sense_translations ORDER BY sense_id, id) t
      WHERE t.sense_id = senses.id
    SQL
    drop_table :sense_translations
    add_column :senses, :unit, :string
    add_column :senses, :unit_key, :string
    execute "UPDATE senses SET unit = lemmas.text, unit_key = lemmas.key FROM lemmas WHERE lemmas.id = senses.lemma_id"
    remove_reference :senses, :lemma
    add_index :senses, %i[language_id native_language_id unit_key]
    remove_column :captured_terms, :form
    remove_column :languages, :lemmas_imported_at
    drop_table :inflections
    drop_table :lemmas
  end
end
