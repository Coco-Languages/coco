require "rails_helper"

RSpec.describe SensePicker do
  let(:language) { create(:language, :español) }
  let(:senses) do
    %w[asiento dinero].map do |gloss|
      create(:sense, language: language, text: "banco",
                     data: { "short_gloss" => { "disambiguator" => gloss, "translation" => "bench/bank" } })
    end
  end

  def api_returns(body, code: 200)
    allow(HTTParty).to receive(:post).and_return(double(code: code, body: body.to_json))
  end

  it "manda la lista numerada y lee la elección" do
    api_returns({ "content" => [ { "type" => "text", "text" => '{"choice":2}' } ], "usage" => { "input_tokens" => 80 } })
    expect(described_class.call_api("banco", "Fui al banco.", senses)).to eq([ 2, { "input_tokens" => 80 } ])
    expect(HTTParty).to have_received(:post) do |_url, opts|
      body = JSON.parse(opts[:body])
      expect(body["model"]).to eq("claude-haiku-5-5")
      expect(body["messages"][0]["content"]).to include("1. banco — asiento\n2. banco — dinero")
      expect(body.dig("output_config", "format", "schema", "properties", "choice", "enum")).to eq([ 0, 1, 2 ])
    end
  end

  it "same_sense usa el prompt de fusión y devuelve el número elegido" do
    api_returns({ "content" => [ { "type" => "text", "text" => '{"choice":1}' } ] })
    expect(described_class.same_sense(senses.last, [ senses.first ])).to eq(1)
    expect(HTTParty).to have_received(:post) do |_url, opts|
      body = JSON.parse(opts[:body])
      expect(body["system"]).to include("editor de un diccionario")
      expect(body["model"]).to eq("claude-sonnet-5-5")
      expect(body["messages"][0]["content"]).to include("Nueva: banco — dinero", "1. banco — asiento")
    end
  end

  it "same_sense marca la acepción que el usuario rechazó, con su oración" do
    api_returns({ "content" => [ { "type" => "text", "text" => '{"choice":0}' } ] })
    nueva = create(:sense, language: language, text: "banco", data: { "short_gloss" => { "disambiguator" => "mueble" } })
    described_class.same_sense(nueva, senses, rejected: { sense: senses.last, sentence: "Un banco de madera." })
    expect(HTTParty).to have_received(:post) do |_url, opts|
      content = JSON.parse(opts[:body])["messages"][0]["content"]
      expect(content).to include("1. banco — asiento\n2. banco — dinero\n   RECHAZADA para la oración: «Un banco de madera.»")
    end
  end

  it "un error de la API no rompe la búsqueda: cuenta como ninguna" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    api_returns({ "error" => "overloaded" }, code: 529)

    sense, meta = described_class.pick(word: "banco", context: "Fui al banco.", candidates: senses)
    expect(sense).to be_nil
    expect(meta["picker_error"]).to include("529")
  end
end
