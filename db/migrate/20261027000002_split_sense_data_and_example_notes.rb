# Cada dato de una acepción vive en un solo lugar (ver Sense):
#   - senses.data: solo la parte en idioma meta (antes: la respuesta completa con que nació).
#   - sense_translations.data: solo lo de ese nativo (antes: la respuesta completa para ese nativo).
#   - sense_examples: lo que agrega ESA oración (contextual_meaning), en meta y en el nativo de quien
#     la buscó (antes solo estaba dentro de ai_responses.response_json).
class SplitSenseDataAndExampleNotes < ActiveRecord::Migration[8.1]
  class MigrationSense < ActiveRecord::Base
    self.table_name = "senses"
  end

  class MigrationTranslation < ActiveRecord::Base
    self.table_name = "sense_translations"
  end

  def up
    add_column :sense_examples, :contextual_meaning, :text        # en idioma meta
    add_column :sense_examples, :contextual_meaning_native, :text # en el nativo de quien la buscó
    add_reference :sense_examples, :native_language, foreign_key: { to_table: :languages }

    # las filas que ya existen guardaban respuestas completas: se reducen a su parte
    MigrationTranslation.find_each { |row| row.update_columns(data: native_part(row.data)) if row.data.key?("meaning") }
    MigrationSense.find_each { |row| row.update_columns(data: target_part(row.data)) if row.data.key?("meaning") }
    execute <<~SQL
      UPDATE sense_examples SET
        contextual_meaning = NULLIF(ai_responses.response_json #>> '{meaning,target_language_version,contextual_meaning}', ''),
        contextual_meaning_native = NULLIF(ai_responses.response_json #>> '{meaning,native_language_version,contextual_meaning}', ''),
        native_language_id = (ai_responses.meta ->> 'native_language_id')::bigint
      FROM ai_responses WHERE ai_responses.id = sense_examples.ai_response_id
    SQL
  end

  def down
    remove_reference :sense_examples, :native_language, foreign_key: { to_table: :languages }
    remove_column :sense_examples, :contextual_meaning_native
    remove_column :sense_examples, :contextual_meaning
    # senses.data y sense_translations.data quedan reducidos: el resto sigue en ai_responses
  end

  private

  # copias de Sense.target_part / Sense.native_part de este momento (la migración no depende del modelo)
  def target_part(answer)
    target = answer.dig("meaning", "target_language_version") || {}
    { "frequency_level" => answer["frequency_level"], "register" => answer["register"], "region" => answer["region"],
      "short_gloss" => { "disambiguator" => answer.dig("short_gloss", "disambiguator") },
      "meaning" => { "target_language_version" => {
        "primary_meaning" => target["primary_meaning"], "most_common_meaning" => target["most_common_meaning"],
        "commonality" => target["commonality"],
        "example_sentences" => Array(target["example_sentences"]).map { |example| { "sentence" => example["sentence"] } }
      } } }
  end

  def native_part(answer)
    native = answer.dig("meaning", "native_language_version") || {}
    { "gloss_translation" => answer.dig("short_gloss", "translation"),
      "primary_meaning" => native["primary_meaning"], "most_common_meaning" => native["most_common_meaning"],
      "example_translations" => Array(answer.dig("meaning", "target_language_version", "example_sentences")).map { |example| example["translation"] } }
  end
end
