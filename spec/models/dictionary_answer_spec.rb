require "rails_helper"

RSpec.describe DictionaryAnswer do
  def missing(word = "banco", **changes)
    described_class.new(AiDictionary.test_data(word).merge(changes.transform_keys(&:to_s))).missing
  end

  let(:blank_gloss) { { "translation" => "", "disambiguator" => "" } }

  it "una palabra necesita traducción, seña y significado en los dos idiomas; los ejemplos no" do
    expect(missing).to eq([])
    expect(missing(short_gloss: blank_gloss, meaning: nil)).to eq(%w[translation disambiguator meaning native_meaning])
    meaning = AiDictionary.test_data("x")["meaning"]
    expect(missing(meaning: meaning.deep_merge("target_language_version" => { "example_sentences" => [] }))).to eq([])
    expect(missing(meaning: meaning.deep_merge("native_language_version" => { "primary_meaning" => " " }))).to eq(%w[native_meaning])
  end

  it "una oración (lemma null) vale solo con su traducción" do
    expect(missing(lemma: nil, meaning: nil)).to eq([])
    expect(missing(lemma: nil, meaning: nil, short_gloss: blank_gloss, brief_meaning: "Significa: …")).to eq(%w[translation])
  end

  it "¿cómo digo? necesita una opción con su frase; otro idioma e irreconocible ya son una respuesta" do
    native = { detected_case: "native_language", meaning: nil, short_gloss: blank_gloss }
    expect(missing(**native, translation_options: nil)).to eq(%w[translation_options])
    expect(missing(**native, translation_options: [ { "target_phrase" => "" } ])).to eq(%w[translation_options])
    expect(missing(**native, translation_options: [ { "target_phrase" => "presentar" } ])).to eq([])
    %w[other_language unrecognizable].each { |kind| expect(missing(detected_case: kind, meaning: nil, short_gloss: blank_gloss)).to eq([]) }
  end

  it "sin una clase conocida, o con otra forma, no es una respuesta" do
    [ nil, {}, "texto", [] ].each { |data| expect(described_class.new(data).missing).to eq(%w[detected_case]) }
    [ nil, "", "target" ].each { |kind| expect(missing(detected_case: kind)).to eq(%w[detected_case]) }
    expect(missing(short_gloss: "bank", meaning: [ "x" ])).to eq(%w[translation disambiguator meaning native_meaning])
  end

  it "sentence? no cuenta las respuestas de antes de que existiera lemma" do
    expect(described_class.new("detected_case" => "target_language", "lemma" => nil)).to be_sentence
    expect(described_class.new("detected_case" => "target_language")).not_to be_sentence
    expect(described_class.new(nil)).not_to be_sentence
  end
end
