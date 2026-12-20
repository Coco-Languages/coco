class CreateTexts < ActiveRecord::Migration[8.0]
  def change
    create_table :texts, comment: "Lo que el usuario pega para leer (Leer) y, más adelante, lo que escribe (Escribir): una sola tabla para los dos pasos del ciclo (coco-hq docs/mvp.md, OK de esquema de Michael 12/12)" do |t|
      t.references :user, null: false, foreign_key: true
      t.references :language, null: false, foreign_key: true, comment: "El idioma META del texto (el que aprendes), como captured_terms"
      t.string :kind, null: false, default: "read", comment: "'read' = lo pegaste para leerlo (Leer); 'write' = lo escribiste tú (Escribir, todavía no existe)"
      t.string :title, null: false, comment: "Sale de las primeras palabras si no se escribe uno"
      t.text :body, null: false, comment: "El texto tal cual se pegó (letra de canción, artículo, transcripción, chat)"
      t.string :source, comment: "De dónde viene, opcional: un enlace o un nombre ('Bad Bunny, Tití me preguntó')"
      t.timestamps
    end
    add_index :texts, %i[user_id language_id created_at]
  end
end
