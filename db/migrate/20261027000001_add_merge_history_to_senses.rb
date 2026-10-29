# Las acepciones fusionadas (SenseDedupeJob) no se borran: quedan como historia del diccionario,
# apuntando a la que las absorbió. Sus entradas, ejemplos y traducciones pasan a la viva; la fila
# guarda su `data` original y por qué se fusionó (merge_meta: modelo, elección, rechazo).
class AddMergeHistoryToSenses < ActiveRecord::Migration[8.1]
  def change
    add_reference :senses, :merged_into, foreign_key: { to_table: :senses }
    add_column :senses, :merged_at, :datetime
    add_column :senses, :merge_meta, :jsonb
  end
end
