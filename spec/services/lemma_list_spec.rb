require "rails_helper"

RSpec.describe LemmaList do
  let(:language) { create(:language, :español) }
  let(:text) { "﻿ir\tfui\r\nser\tfui\r\nir\tvoy\r\ncorrer\tCorriste\r\nmejor\tmejor\r\n\r\n" }

  it "siembra lemas y formas (fui → ir y ser), salta las iguales al lema y marca el idioma" do
    expect(described_class.import!(language, text)).to eq(4)

    expect(Lemma.where(language: language).pluck(:key)).to contain_exactly("ir", "ser", "correr")
    expect(Lemma.possible_for("fui", language: language).pluck(:key)).to contain_exactly("ir", "ser")
    expect(Inflection.find_by(form: "corriste").source).to eq("list")
    expect(language.reload.lemmas_imported_at).to be_present
  end

  it "al arrancar carga todos los idiomas que se ofrecen, aunque nadie se haya registrado con ellos" do
    allow(described_class).to receive(:import!)
    described_class.import_pending

    expect(Language.pluck(:code)).to match_array(Language::OFFERED.keys)
    expect(described_class).to have_received(:import!).exactly(Language::OFFERED.size).times
  end

  it "re-correrla no duplica nada, y respeta lo que la IA ya había aprendido" do
    Inflection.learn!("voy", Lemma.for!(language, "ir"))
    described_class.import!(language, text)
    expect { described_class.import!(language, text) }.not_to change(Inflection, :count)
    expect(Inflection.where(form: "voy").pluck(:source)).to eq([ "ai" ])
  end
end
