class CreateSharedDefinitions < ActiveRecord::Migration[8.1]
  def change
    create_table :shared_definitions, comment: "Una definición compartida con un link público (/d/:token), p. ej. buscada para un amigo. Copia congelada: las acepciones se fusionan y las respuestas cambian, el link no" do |t|
      t.references :user, null: false, foreign_key: true, comment: "Quien la compartió"
      t.references :captured_term, foreign_key: { on_delete: :nullify }, comment: "La entrada de quien compartió de donde salió; nil si se borró"
      t.references :sense, foreign_key: true, comment: "La acepción que se explicó, tal como era al compartir (no sigue las fusiones: para eso, senses.merged_into_id). nil si la búsqueda no tuvo acepción (sin oración, frase entera, error del elegidor)"
      t.string :token, null: false, index: { unique: true }, comment: "La parte secreta del link /d/:token (has_secure_token): sin él la página no se encuentra"
      t.references :language, null: false, foreign_key: true, comment: "El idioma de la palabra (el meta de la búsqueda)"
      t.references :native_language, null: false, foreign_key: { to_table: :languages }, comment: "El idioma en que se explica: el de quien la recibe. La página pública sale en ese idioma si la interfaz lo tiene"
      t.string :word, null: false, comment: "Lo que se buscó, tal cual"
      t.text :context, comment: "La oración que se pegó con la búsqueda; se muestra en la página pública"
      t.jsonb :summary, null: false, default: {}, comment: "La cabeza como la pinta dictionary/_term_head (TermSummary, sin veredicto: no sabemos el nivel de quien la recibe)"
      t.jsonb :response_json, null: false, default: {}, comment: "La respuesta completa (forma de AiDictionary) al compartir"
      t.integer :views_count, null: false, default: 0, comment: "Cuántas veces se abrió el link sin ser quien lo compartió"
      t.timestamps
    end
  end
end
