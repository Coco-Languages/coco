require "rails_helper"
require Rails.root.join("script/regression/checks")

# Lo que se propone publicar (db/corrections) pasa por las mismas comprobaciones que las respuestas de la IA,
# gratis y antes de que nadie lo lea. El 25/12 se propuso una seña para «have something done» que el caso de
# cases.yml ya rechazaba, porque nadie las corrió (Michael, revisión de coco#117).
RSpec.describe "db/corrections" do
  cases = YAML.load_file(Rails.root.join("script/regression/cases.yml")).select { |spec| spec["prod"] }.index_by { |spec| spec["prod"] }

  def problems(spec, row)
    native = row["translations"].fetch(spec["native"])
    answer = row["data"].deep_merge("meaning" => { "native_language_version" => native })
    check_languages(spec, answer) + check_one_sense(spec, answer)
  end

  Rails.root.glob("db/corrections/*.yml").each do |file|
    YAML.safe_load_file(file).each do |row|
      it "#{file.basename('.yml')} · #{row['sense']} #{row['lemma']}" do
        expect(cases).to have_key(row["sense"]), "falta su caso en cases.yml (prod: #{row['sense']})"
        expect(problems(cases[row["sense"]], row)).to be_empty
      end
    end
  end

  it "rechaza las señas que se propusieron el 25/12" do
    rows = YAML.safe_load_file(Rails.root.join("db/corrections/2026-12-25.yml")).index_by { |row| row["sense"] }
    { 134 => "suffer something bad done by others", 105 => "said to return a friendly feeling" }.each do |id, hint|
      bad = rows[id].deep_merge("data" => { "short_gloss" => { "disambiguator" => hint } })
      expect(problems(cases[id], bad)).to include(/la seña trae/)
    end
  end
end
