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

  # tal como quedaron en prod (respuestas 7 a 209, 2026-12-25)
  it "repairs broken accents, whichever alphabet each one came from" do
    { "mÃĄquina" => "máquina", "MĂĄs" => "Más", "anotÃĐ" => "anoté", "telĂŠfono" => "teléfono", "telĂ©fono" => "teléfono",
      "versiÃŗn" => "versión", "reuniÃģn" => "reunión", "echĂł" => "echó", "comĂşn" => "común", "Ãștil" => "útil",
      "pequeÃąa" => "pequeña", "aĂąo" => "año", "Ăšsalo" => "Úsalo", "Ă‰l" => "Él", "ÂżPuedo" => "¿Puedo",
      "aquĂ\u00AD" => "aquí", "energÃ\u00ADa" => "energía", "DeberÃas" => "Deberías", "rÃo" => "río",
      "bÃosquedas" => "búsquedas", "perÃodo" => "período", "nºmero" => "número", "ÃL dio" => "Él dio" }.each do |broken, whole|
      expect(described_class.garbled?(broken)).to be(true), broken
      expect(described_class.repair(broken)).to eq(whole)
    end
  end

  it "leaves real accents alone in every language" do
    [ "¿Qué pequeño año común, Él?", "n.º 3, nº 4, los nºs", "NÃO, SÃO PAULO, MÃE, não, irmã", "Âge, âme, château, À côté, garçon",
      "Übung, größer", "perché, città, È vero", "«hola»" ].each do |text|
      expect(described_class.garbled?(text)).to be(false), text
      expect(described_class.repair(text)).to eq(text)
    end
  end
end
