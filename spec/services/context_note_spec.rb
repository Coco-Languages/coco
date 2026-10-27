require "rails_helper"

RSpec.describe ContextNote do
  let(:english) { Language.find_by(code: "en") || create(:language, :inglés) }
  let(:sense) do
    create(:sense, text: "banco", data: {
             "short_gloss" => { "disambiguator" => "asiento largo" },
             "meaning" => { "target_language_version" => { "primary_meaning" => "Asiento para varias personas.",
                                                           "most_common_meaning" => "Lo más común: el del dinero." } }
           })
  end

  def api_returns(output)
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    body = { "content" => [ { "type" => "text", "text" => output.to_json } ], "usage" => { "output_tokens" => 20 } }
    allow(HTTParty).to receive(:post).and_return(double(code: 200, body: body.to_json))
  end

  it "manda la acepción y la oración, y devuelve la nota en los dos idiomas" do
    api_returns("contextual_meaning_target" => "Aquí: uno de madera.", "contextual_meaning_native" => "Here: a wooden one.")

    note, meta = described_class.write(sense: sense, word: "bancos", sentence: "Había bancos de madera.", native_language: english)
    expect(note).to eq("target" => "Aquí: uno de madera.", "native" => "Here: a wooden one.")
    expect(meta).to include("note_model" => "claude-haiku-5-5", "note_usage" => { "output_tokens" => 20 })
    expect(HTTParty).to have_received(:post) do |_url, opts|
      body = JSON.parse(opts[:body])
      expect(body["thinking"]).to eq("type" => "disabled")
      expect(JSON.parse(body["messages"][0]["content"])).to include(
        "word" => "bancos", "sentence" => "Había bancos de madera.", "lemma" => "banco", "short_hint" => "asiento largo",
        "meaning" => "Asiento para varias personas.", "most_common_meaning" => "Lo más común: el del dinero."
      )
    end
  end

  it "si la oración no agrega nada, no hay nota" do
    api_returns("contextual_meaning_target" => nil, "contextual_meaning_native" => nil)
    expect(described_class.write(sense: sense, word: "banco", sentence: "Un banco.", native_language: english).first).to be_nil
  end

  it "un error de la API no rompe la búsqueda: sin nota" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    allow(HTTParty).to receive(:post).and_raise(Net::ReadTimeout)
    note, meta = described_class.write(sense: sense, word: "banco", sentence: "Un banco.", native_language: english)
    expect(note).to be_nil
    expect(meta).to have_key("note_error")
  end
end
