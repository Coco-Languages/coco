require "rails_helper"

# Casos reales de producción (2026-12-25): lo buscado, la unidad, el lema y la traducción que dio la IA.
RSpec.describe TermSummary, ".seen" do
  def seen(searched, unit, lemma, translation)
    described_class.seen({ "analyzed_unit" => unit, "form_translation" => translation }, searched, lemma)
  end

  def here(text, translation) = { "form" => nil, "form_translation" => nil, "here" => { "text" => text, "translation" => translation } }
  def form(text, translation) = { "form" => text, "form_translation" => translation, "here" => nil }

  it "una frase va en su propia línea, con su traducción" do
    expect(seen("had", "had his car stolen", "have something done", "le robaron el coche")).to eq(here("had his car stolen", "le robaron el coche"))
    expect(seen("noticed", "get noticed", "notice", "se fije en ti")).to eq(here("get noticed", "se fije en ti"))
    expect(seen("cracking up", "crack up", "crack up", "riéndose a carcajadas")).to eq(here("cracking up", "riéndose a carcajadas"))
  end

  it "si buscaste un pedazo de la expresión, la traducción va sola: no es la de ese pedazo" do
    expect(seen("wires", "get wires crossed", "get wires crossed", "se cruzaron los cables")).to eq(here(nil, "se cruzaron los cables"))
  end

  it "una sola palabra va entre paréntesis, junto al término" do
    expect(seen("fui", nil, "ir", "I went")).to eq(form("fui", "I went"))
    expect(seen("corre", nil, "correr", "")).to eq(form("corre", nil))
    expect(seen("lares?", "lares", "lar", "household gods")).to eq(form("lares", "household gods"))
  end

  it "sin nada que añadir, nada" do
    expect(seen("correr", nil, "correr", "")).to eq(form(nil, nil))
    expect(seen("onda", "qué onda", "qué onda", "")).to eq(form(nil, nil))
    expect(seen("aporvechar", "aprovechar", "aprovechar", "")).to eq(form(nil, nil)) # un error de escritura no es una forma
  end
end
