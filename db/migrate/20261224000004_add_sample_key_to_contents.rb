# Una lectura de Coco agregada a tu biblioteca recuerda cuál fue por su clave estable (config/
# sample_contents.yml, "es-ahorita"), no por el título ni el texto, que se pueden corregir (revisión de
# Michael a coco#90, 24/12/2026). Más adelante el contenido curado puede volverse un Content compartido
# con un UserContent por persona; hoy cada quien tiene su copia.
class AddSampleKeyToContents < ActiveRecord::Migration[8.1]
  def change
    add_column :contents, :sample_key, :string,
               comment: "La lectura de Coco de la que salió este contenido (la clave en config/sample_contents.yml, p. ej. 'es-ahorita'); nil = lo pegó alguien. Con ella sale su foto y deja de salir en «Descubre»"
  end
end
