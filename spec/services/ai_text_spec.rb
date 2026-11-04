require "rails_helper"

RSpec.describe AiText do
  # lo que devolvió JSON.parse en "give away" (2026-10-31): el modelo escapó dos veces
  it "decodes literal \\u escapes, including emoji surrogate pairs" do
    expect(described_class.repair('Es la opci\u00f3n m\u00e1s neutral')).to eq("Es la opción más neutral")
    expect(described_class.repair('ok \ud83d\ude00')).to eq("ok 😀")
  end

  it "unescapes quotes and marks a string cut at a trailing backslash" do
    expect(described_class.repair('dijo \"hola\"')).to eq('dijo "hola"')
    expect(described_class.repair('M\u00e1s coloquial. De golpe: \\')).to eq("Más coloquial. De golpe:…")
  end

  it "walks hashes and arrays and leaves clean text alone" do
    data = { "options" => [ { "note" => 'situaci\u00f3n' } ], "band" => 3, "gloss" => "más" }
    expect(described_class.garbled?(data)).to be true
    expect(described_class.repair(data)).to eq("options" => [ { "note" => "situación" } ], "band" => 3, "gloss" => "más")
    expect(described_class.garbled?(described_class.repair(data))).to be false
    expect(described_class.repair("C:\\ruta normal")).to eq("C:\\ruta normal")
  end
end
