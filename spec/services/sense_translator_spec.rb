require "rails_helper"

RSpec.describe SenseTranslator do
  let(:french) { create(:language, :francés) }
  let(:sense) do
    create(:sense, text: "llevar", data: {
             "short_gloss" => { "disambiguator" => "transportar a otro lugar" },
             "frequency_level" => 2,
             "meaning" => {
               "target_language_version" => {
                 "primary_meaning" => "Mover algo de un lugar a otro.", "base_meaning" => "mover; de ahí, tener puesto.",
                 "commonality" => "muy común", "example_sentences" => [ { "sentence" => "Lleva la caja." } ]
               }
             }
           }, translation: { "gloss_translation" => "carry, take", "primary_meaning" => "To move something.",
                             "base_meaning" => nil, "example_translations" => [ "Carry the box." ] })
  end

  def api_returns(output)
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    body = { "content" => [ { "type" => "text", "text" => output.to_json } ], "usage" => { "output_tokens" => 40 } }
    allow(HTTParty).to receive(:post).and_return(double(code: 200, body: body.to_json))
  end

  it "traduce solo lo que depende del nativo: el resto queda en la acepción, y la respuesta se arma de las dos" do
    api_returns("gloss_translation" => "porter, emmener", "primary_meaning" => "Déplacer quelque chose.",
                "base_meaning" => "déplacer ; de là, porter (un vêtement).", "example_translations" => [ "Porte la boîte." ])

    data, meta = described_class.translate(sense, french)
    expect(data).to eq("gloss_translation" => "porter, emmener", "primary_meaning" => "Déplacer quelque chose.",
                       "base_meaning" => "déplacer ; de là, porter (un vêtement).", "example_translations" => [ "Porte la boîte." ])

    sense.translate!(french, data)
    answer = sense.data_for("llevo", french)
    expect(answer["short_gloss"]).to eq("disambiguator" => "transportar a otro lugar", "translation" => "porter, emmener")
    expect(answer["frequency_level"]).to eq(2)
    expect(answer.dig("meaning", "target_language_version", "primary_meaning")).to eq("Mover algo de un lugar a otro.")
    expect(answer.dig("meaning", "target_language_version", "example_sentences"))
      .to eq([ { "sentence" => "Lleva la caja.", "translation" => "Porte la boîte." } ])
    expect(answer.dig("meaning", "native_language_version")).to include("primary_meaning" => "Déplacer quelque chose.",
                                                                         "base_meaning" => "déplacer ; de là, porter (un vêtement).",
                                                                         "contextual_meaning" => nil, "commonality" => "muy común")
    expect(meta).to include("translator_model" => "claude-haiku-5-5", "translator_usage" => { "output_tokens" => 40 })
    expect(HTTParty).to have_received(:post) do |_url, opts|
      content = JSON.parse(JSON.parse(opts[:body])["messages"][0]["content"])
      expect(content).to include("word" => "llevar", "native_language" => "Frances", "example_sentences" => [ "Lleva la caja." ],
                                 "base_meaning" => "mover; de ahí, tener puesto.")
      expect(content["reference_translation"]).to eq("gloss" => "carry, take", "meaning" => "To move something.")
    end
  end

  it "una acepción de antes de base_meaning sigue mostrando su most_common_meaning" do
    sense.update!(data: sense.data.deep_merge("meaning" => { "target_language_version" => { "base_meaning" => nil, "most_common_meaning" => "Lo más común: tener puesto." } }))
    sense.translations.first.update!(data: sense.translations.first.data.merge("most_common_meaning" => "Most common: to wear."))
    answer = sense.data_for("llevo", sense.translations.first.native_language)
    expect(answer.dig("meaning", "target_language_version")).to include("base_meaning" => nil, "most_common_meaning" => "Lo más común: tener puesto.")
    expect(answer.dig("meaning", "native_language_version")).to include("most_common_meaning" => "Most common: to wear.")
  end

  it "si faltan traducciones de ejemplos, falla (y la búsqueda sigue con la llamada completa)" do
    api_returns("gloss_translation" => "porter", "primary_meaning" => "Déplacer.", "base_meaning" => nil, "example_translations" => [])
    expect { described_class.translate(sense, french) }.to raise_error(/1 ejemplos, 0 traducciones/)
  end
end
