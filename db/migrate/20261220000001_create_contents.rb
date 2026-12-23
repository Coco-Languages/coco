class CreateContents < ActiveRecord::Migration[8.0]
  def change
    create_table :contents, comment: "Algo que se consume o se produce en un idioma (Michael, 23/12/2026: Coco es multimedia). Hoy, el texto que pegas en Consumir (una letra, un artículo, un chat); más adelante, la transcripción de un audio o video. Es compartible: la relación de cada persona con él va en user_contents, así que tu output puede ser el input de otro sin copiar el texto" do |t|
      t.references :language, null: false, foreign_key: true, comment: "El idioma del contenido (el que se aprende con él)"
      t.references :added_by, foreign_key: { to_table: :users, on_delete: :nullify },
                   comment: "Quién lo subió a Coco. No es su autor (el cantante de una canción, quien escribió el artículo): eso irá en su propia columna (Michael, 23/12/2026). nil si esa cuenta se borró y el contenido sigue en la biblioteca de otros"
      t.string :title, null: false, comment: "Sale de las primeras palabras si no se escribe uno"
      t.text :body, null: false, comment: "El texto tal cual se pegó (letra de canción, artículo, transcripción, chat)"
      t.string :source, comment: "De dónde viene, opcional: un enlace o un nombre ('Bad Bunny, Tití me preguntó')"
      t.timestamps
    end

    create_table :user_contents, comment: "La relación de una persona con un contenido: está en su biblioteca, y lo consume (input) o lo produjo (output). Compartir = otra fila para otra persona con el mismo contenido. Los borradores, las correcciones y el feedback de quien escribe irán aquí, privados (Michael, 23/12/2026)" do |t|
      t.references :user, null: false, foreign_key: true, index: false
      t.references :content, null: false, foreign_key: true
      t.string :kind, null: false, default: "input", comment: "'input' = lo consumes (Consumir; hoy, texto pegado); 'output' = lo produjiste tú (Comunicarte, todavía no existe)"
      t.timestamps comment: nil
    end
    change_column_comment :user_contents, :created_at, "Cuándo lo agregaste a tu biblioteca: cuenta como día de aprendizaje (DailyActivity)"
    add_index :user_contents, %i[user_id content_id], unique: true
    add_index :user_contents, %i[user_id created_at]
  end
end
