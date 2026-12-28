require "rails_helper"

RSpec.describe SenseTranslator do
  let(:french) { create(:language, :francés) }
  let(:sense) do
    create(:sense, text: "llevar", data: {
             "short_gloss" => { "disambiguator" => "transportar a otro lugar" },
             "frequency_level" => 2,
             "meaning" => {
               "target_language_version" => {
                 "primary_meaning" => "Mover algo de un lugar a otro.", "base_meaning" => "mover", "base_connection" => "lo que llevas encima",
                 "commonality" => "muy común", "example_sentences" => [ { "sentence" => "Lleva la caja." } ]
               }
             }
           }, translation: { "gloss_translation" => "carry, take", "primary_meaning" => "To move something.",
                             "base_meaning" => nil, "base_connection" => nil, "example_translations" => [ "Carry the box." ] })
  end

  def api_returns(output)
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    body = { "content" => [ { "type" => "text", "text" => output.to_json } ], "usage" => { "output_tokens" => 40 } }
    allow(HTTParty).to receive(:post).and_return(double(code: 200, body: body.to_json))
  end

  it "traduce solo lo que depende del nativo: el resto queda en la acepción, y la respuesta se arma de las dos" do
    api_returns("gloss_translation" => "porter, emmener", "primary_meaning" => "Déplacer quelque chose.",
                "base_meaning" => "déplacer", "base_connection" => "ce que tu portes sur toi", "example_translations" => [ "Porte la boîte." ])

    data, meta = described_class.translate(sense, french)
    expect(data).to eq("gloss_translation" => "porter, emmener", "primary_meaning" => "Déplacer quelque chose.",
                       "base_meaning" => "déplacer", "base_connection" => "ce que tu portes sur toi", "example_translations" => [ "Porte la boîte." ])

    sense.translate!(french, data, of: sense.data)
    answer = sense.data_for("llevo", french)
    expect(answer["short_gloss"]).to eq("disambiguator" => "transportar a otro lugar", "translation" => "porter, emmener")
    expect(answer["frequency_level"]).to eq(2)
    expect(answer.dig("meaning", "target_language_version", "primary_meaning")).to eq("Mover algo de un lugar a otro.")
    expect(answer.dig("meaning", "target_language_version", "example_sentences"))
      .to eq([ { "sentence" => "Lleva la caja.", "translation" => "Porte la boîte." } ])
    expect(answer.dig("meaning", "native_language_version")).to include("primary_meaning" => "Déplacer quelque chose.",
                                                                         "base_meaning" => "déplacer", "base_connection" => "ce que tu portes sur toi",
                                                                         "contextual_meaning" => nil, "commonality" => "muy común")
    expect(meta).to include("translator_model" => "claude-haiku-5-5", "translator_usage" => { "output_tokens" => 40 })
    expect(HTTParty).to have_received(:post) do |_url, opts|
      content = JSON.parse(JSON.parse(opts[:body])["messages"][0]["content"])
      expect(content).to include("word" => "llevar", "native_language" => "Frances", "example_sentences" => [ "Lleva la caja." ],
                                 "base_meaning" => "mover", "base_connection" => "lo que llevas encima")
      expect(content["reference_translation"]).to eq("gloss" => "carry, take", "meaning" => "To move something.")
    end
  end

  it "traduce «Cómo se usa» y la arma en las dos versiones; sin nota, queda vacía" do
    sense.data["meaning"]["target_language_version"]["usage_note"] = "Lleva complemento: llevar algo."
    sense.save!
    api_returns("gloss_translation" => "porter", "primary_meaning" => "Déplacer.", "base_meaning" => nil, "base_connection" => nil,
                "example_translations" => [ "Porte la boîte." ], "usage_note" => "Avec un complément : llevar algo.")

    data, = described_class.translate(sense, french)
    expect(data["usage_note"]).to eq("Avec un complément : llevar algo.")
    expect(HTTParty).to have_received(:post) do |_url, opts|
      expect(JSON.parse(JSON.parse(opts[:body])["messages"][0]["content"])["usage_note"]).to eq("Lleva complemento: llevar algo.")
    end
    sense.translate!(french, data, of: sense.data)
    answer = sense.data_for("llevo", french)
    expect(answer.dig("meaning", "target_language_version", "usage_note")).to eq("Lleva complemento: llevar algo.")
    expect(answer.dig("meaning", "native_language_version", "usage_note")).to eq("Avec un complément : llevar algo.")
  end

  it "si faltan traducciones de ejemplos, falla (y la búsqueda sigue con la llamada completa)" do
    api_returns("gloss_translation" => "porter", "primary_meaning" => "Déplacer.", "base_meaning" => nil, "base_connection" => nil, "example_translations" => [])
    expect { described_class.translate(sense, french) }.to raise_error(/1 ejemplos, 0 traducciones/)
  end

  it "si la traducción viene vacía, falla: no se queda para todos los de ese idioma" do
    api_returns("gloss_translation" => "", "primary_meaning" => "Déplacer.", "base_meaning" => nil, "base_connection" => nil, "example_translations" => [ "Porte la boîte." ])
    expect { described_class.translate(sense, french) }.to raise_error(/traducción vacía/)
  end
end
