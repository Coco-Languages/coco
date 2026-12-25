require "rails_helper"
require Rails.root.join("script/regression/checks")

RSpec.describe "script/regression/checks" do
  let(:spec) { { "word" => "cher", "target" => "fr", "native" => "es" } }

  def answer(hint:, definition: "Qui coûte beaucoup d'argent.", note: nil, native: "Que cuesta mucho dinero.")
    { "detected_case" => "target_language", "lemma" => "cher", "short_gloss" => { "disambiguator" => hint, "translation" => "caro" },
      "meaning" => { "target_language_version" => { "primary_meaning" => definition, "contextual_meaning" => note },
                     "native_language_version" => { "primary_meaning" => native } } }
  end

  it "avisa cuando un campo viene en el idioma del otro lado" do
    expect(check(spec, answer(hint: "que cuesta mucho dinero"), "cher")).to eq([ "idioma: la seña vino en es" ])
    expect(check(spec, answer(hint: "qui coûte beaucoup", native: "Qui coûte beaucoup d'argent."), "cher"))
      .to eq([ "idioma: la definición en tu idioma vino en fr" ])
  end

  it "no avisa si todo viene en su idioma, ni por lo que va citado" do
    expect(check(spec, answer(hint: "qui coûte beaucoup d'argent"), "cher")).to be_empty
    note = "Pour un Espagnol, 'que cuesta mucho dinero' se dit ainsi."
    expect(check(spec, answer(hint: "qui coûte beaucoup d'argent", note: note), "cher")).to be_empty
    # casi todas las palabras son iguales en español (regresión del 25/12)
    expect(wrong_language("sentir medo de repente por algo inesperado", "pt", "es")).to be_nil
  end

  it "el lema se compara sin los signos de los bordes, y nada más" do
    lemma_problem = ->(lemma) { check(spec.merge("lemma" => [ "qué onda" ]), answer(hint: "qui coûte beaucoup d'argent").merge("lemma" => lemma), "cher") }
    expect(lemma_problem.("¿qué onda?")).to be_empty
    expect(lemma_problem.("¡Qué onda!")).to be_empty
    expect(lemma_problem.("onda")).to eq([ 'lema "onda"' ])
    expect(lemma_problem.("que onda")).to eq([ 'lema "que onda"' ])
  end

  it "cada idioma que se ofrece tiene su lista de palabras y su nombre en inglés" do
    expect(COMMON_WORDS.keys).to match_array(Language::OFFERED.keys)
    expect(Language::ENGLISH_NAMES.keys).to eq(Language::OFFERED.keys)
  end
end
