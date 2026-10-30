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

  it "manda la lista numerada y el nativo, y lee la elección y la nota de la oración" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    senses.last.update!(data: senses.last.data.merge("meaning" => { "target_language_version" => { "base_meaning" => "asiento largo" } }))
    output = { "choice" => 2, "note_kind" => "reference", "contextual_meaning_target" => "Aquí: el de la esquina.", "contextual_meaning_native" => "Here: the one on the corner.",
               "form_translation" => nil }
    api_returns({ "content" => [ { "type" => "text", "text" => output.to_json } ], "usage" => { "input_tokens" => 80 } })

    sense, meta, note = described_class.pick_sense(word: "banco", context: "Fui al banco.", candidates: senses,
                                             native_language: create(:language, :inglés))
    expect(sense).to eq(senses.last)
    expect(meta).to include("picker_choice" => 2, "picker_note_kind" => "reference", "picker_usage" => { "input_tokens" => 80 })
    expect(note).to eq("target" => "Aquí: el de la esquina.", "native" => "Here: the one on the corner.", "form" => nil)
    expect(HTTParty).to have_received(:post) do |_url, opts|
      body = JSON.parse(opts[:body])
      expect(body["model"]).to eq("claude-haiku-5-5")
      expect(body["thinking"]).to eq("type" => "disabled")
      expect(body["messages"][0]["content"]).to include("native language: Inglés",
                                                        "1. banco — asiento\n2. banco — dinero (literally: asiento largo)")
      schema = body.dig("output_config", "format", "schema")
      expect(schema.dig("properties", "choice", "enum")).to eq([ 0, 1, 2 ])
      expect(schema["required"]).to eq(%w[choice note_kind contextual_meaning_target contextual_meaning_native form_translation])
    end
  end

  it "sin nota de la oración, devuelve igual la traducción de la forma" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    output = { "choice" => 1, "contextual_meaning_target" => nil, "contextual_meaning_native" => nil, "form_translation" => "banks" }
    api_returns({ "content" => [ { "type" => "text", "text" => output.to_json } ] })
    _, _, note = described_class.pick_sense(word: "bancos", context: "Fui a dos bancos.", candidates: senses)
    expect(note).to eq("target" => nil, "native" => nil, "form" => "banks")
  end

  it "sin clase de nota (o con none) no hay nota, aunque el modelo escriba una" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    output = { "choice" => 1, "note_kind" => "none", "contextual_meaning_target" => "Se usa como elogio.",
               "contextual_meaning_native" => "Used as praise.", "form_translation" => "banks" }
    api_returns({ "content" => [ { "type" => "text", "text" => output.to_json } ] })
    _, _, note = described_class.pick_sense(word: "bancos", context: "Fui a dos bancos.", candidates: senses)
    expect(note).to eq("target" => nil, "native" => nil, "form" => "banks")
  end

  it "sin elección no hay nota, aunque el modelo escriba una" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    output = { "choice" => 0, "contextual_meaning_target" => "algo", "contextual_meaning_native" => "something" }
    api_returns({ "content" => [ { "type" => "text", "text" => output.to_json } ] })
    expect(described_class.pick_sense(word: "banco", context: "Fui al banco.", candidates: senses)).to match([ nil, Hash, nil ])
  end

  it "find_duplicate usa el prompt de fusión y devuelve el número elegido" do
    api_returns({ "content" => [ { "type" => "text", "text" => '{"choice":1}' } ] })
    expect(described_class.find_duplicate(senses.last, [ senses.first ])).to eq(1)
    expect(HTTParty).to have_received(:post) do |_url, opts|
      body = JSON.parse(opts[:body])
      expect(body["system"]).to include("editor of a dictionary")
      expect(body["model"]).to eq("claude-sonnet-5-5")
      expect(body["thinking"]).to eq("type" => "adaptive") # nadie la espera: piensa
      expect(body["max_tokens"]).to eq(16_000) # el thinking cuenta dentro de max_tokens
      expect(body["messages"][0]["content"]).to include("New: banco — dinero", "1. banco — asiento")
      expect(body.dig("output_config", "format", "schema", "required")).to eq(%w[choice])
    end
  end

  it "find_duplicate marca la acepción que el usuario rechazó, con su oración" do
    api_returns({ "content" => [ { "type" => "text", "text" => '{"choice":0}' } ] })
    nueva = create(:sense, language: language, text: "banco", data: { "short_gloss" => { "disambiguator" => "mueble" } })
    described_class.find_duplicate(nueva, senses, rejected: { sense: senses.last, sentence: "Un banco de madera." })
    expect(HTTParty).to have_received(:post) do |_url, opts|
      content = JSON.parse(opts[:body])["messages"][0]["content"]
      expect(content).to include("1. banco — asiento\n2. banco — dinero\n   REJECTED for the sentence: «Un banco de madera.»")
    end
  end

  it "un error de la API no rompe la búsqueda: cuenta como ninguna" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    api_returns({ "error" => "overloaded" }, code: 529)

    sense, meta = described_class.pick_sense(word: "banco", context: "Fui al banco.", candidates: senses)
    expect(sense).to be_nil
    expect(meta["picker_error"]).to include("529")
  end
end
