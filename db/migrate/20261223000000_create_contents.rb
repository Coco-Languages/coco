# Antes era 20261220000001_create_texts (tabla texts). Va con otra fecha para que una base que ya corrió
# aquella (en local, mientras coco#90 no estaba mergeado) corra esta igual, sin borrar nada a mano: sus
# textos pasan a contents + user_contents y texts se borra. En producción texts nunca existió.
# Una base que corrió la versión intermedia de coco#90 (contents y user_contents con la fecha vieja,
# 20261220000001, del 23/12/2026 por la tarde) ya tiene las dos tablas, iguales: no se crean otra vez.
class CreateContents < ActiveRecord::Migration[8.0]
  def up
    return copy_old_texts_if_any if table_exists?(:contents)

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

    copy_old_texts_if_any
  end

  def down
    drop_table :user_contents
    drop_table :contents
  end

  private

  def copy_old_texts_if_any
    return unless table_exists?(:texts)

    select_all("SELECT * FROM texts ORDER BY id").each do |text|
      content_id = select_value(<<~SQL)
        INSERT INTO contents (language_id, added_by_id, title, body, source, created_at, updated_at)
        VALUES (#{quote(text["language_id"])}, #{quote(text["user_id"])}, #{quote(text["title"])}, #{quote(text["body"])},
                #{quote(text["source"])}, #{quote(text["created_at"])}, #{quote(text["updated_at"])})
        RETURNING id
      SQL
      kind = %w[write output].include?(text["kind"]) ? "output" : "input"
      execute <<~SQL
        INSERT INTO user_contents (user_id, content_id, kind, created_at, updated_at)
        VALUES (#{quote(text["user_id"])}, #{quote(content_id)}, #{quote(kind)}, #{quote(text["created_at"])}, #{quote(text["updated_at"])})
      SQL
    end
    drop_table :texts
  end
end
