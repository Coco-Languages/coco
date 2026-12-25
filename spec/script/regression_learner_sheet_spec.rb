require "rails_helper"
require Rails.root.join("script/regression/orders.rb")
require Rails.root.join("script/regression/learner_sheet.rb")

RSpec.describe LearnerSheet do
  let(:spec_case) { { "word" => "figure", "sentence" => "I can't figure it out.", "target" => "en", "native" => "es" } }
  let(:data) do
    { "detected_case" => "target_language", "analyzed_unit" => "figure out", "lemma" => "figure out", "form_translation" => "entenderlo",
      "short_gloss" => { "disambiguator" => "find the answer by thinking", "translation" => "entender" }, "frequency_level" => 4,
      "register" => [ "colloquial" ], "brief_meaning" => "NO SE VE", "sentence_meaning" => "TAMPOCO", "translation_options" => [],
      "meaning" => { "target_language_version" => { "primary_meaning" => "To understand something.", "contextual_meaning" => "The remote is hard.",
                                                    "example_sentences" => [ { "sentence" => "Figure it out.", "translation" => "Entiéndelo." } ] },
                     "native_language_version" => { "primary_meaning" => "Entender algo." } } }
  end

  it "enseña lo que enseña la app, en el idioma de quien aprende" do
    text = described_class.text(data, spec_case)

    expect(text).to include("Entrada: figure out", "Traducción: entender", "Seña: find the answer by thinking", "Coloquial",
                            "To understand something.", "Entender algo.", "The remote is hard.", "Ejemplo: Figure it out. — Entiéndelo.")
  end

  it "deja fuera lo que la app no enseña, que además delataría la versión" do
    expect(described_class.text(data, spec_case)).not_to match(/NO SE VE|TAMPOCO/)
  end

  it "sin oración, trae el aviso de la app" do
    expect(described_class.text(data, spec_case.except("sentence"))).to include("Sin oración no se sabe")
  end
end

RSpec.describe "cases_confirm.yml" do
  let(:cases) { YAML.load_file(Rails.root.join("script/regression/cases_confirm.yml")) }

  it "son 150 búsquedas distintas, con su significado, y ninguna está en las otras pruebas" do
    word = ->(c) { [ c["target"], c["word"].downcase.delete(".,?¿!") ] }
    used = %w[cases cases_order].flat_map { |f| YAML.load_file(Rails.root.join("script/regression/#{f}.yml")) }.map(&word)

    expect(cases.map(&word).uniq.size).to eq(150)
    expect(cases).to all(include("target", "native", "means", "kind"))
    expect(cases.map(&word) & used).to be_empty
  end
end
