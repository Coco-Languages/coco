require "rails_helper"

RSpec.describe AiDictionary do
  describe ".lookup sin respuesta de la API" do
    let(:args) { { word_or_phrase: "banco", target_language: "Spanish", native_language: "English" } }

    before do
      allow(Rails.env).to receive(:test?).and_return(false)
      allow(described_class).to receive(:api_key).and_return("key")
    end

    it "reintenta una vez si la API se cuelga, y si vuelve a colgarse lanza AiDictionary::Error" do
      allow(HTTParty).to receive(:post).and_raise(Net::ReadTimeout)

      expect { described_class.lookup(**args) }.to raise_error(AiDictionary::Error, /no respondió/)
      expect(HTTParty).to have_received(:post).twice
    end

    it "si el reintento responde, devuelve esa respuesta" do
      ok = double(code: 200, body: {
        model: "m", stop_reason: "end_turn", usage: {},
        content: [ { type: "text", text: { analyzed_unit: "banco" }.to_json } ]
      }.to_json)
      calls = 0
      allow(HTTParty).to receive(:post) { (calls += 1) == 1 ? raise(Net::ReadTimeout) : ok }

      expect(described_class.lookup(**args).data).to eq("analyzed_unit" => "banco")
    end

    it "un error de red es AiDictionary::Error (el controlador muestra 'intenta de nuevo')" do
      allow(HTTParty).to receive(:post).and_raise(SocketError, "getaddrinfo")

      expect { described_class.lookup(**args) }.to raise_error(AiDictionary::Error, /conectar/)
    end
  end

  describe "esquema" do
    it "los ejemplos van solo en la versión meta (con su traducción al nativo), no en la nativa" do
      versions = AiDictionary::OUTPUT_SCHEMA.dig(:properties, :meaning, :anyOf).find { |v| v[:type] == "object" }[:properties]

      expect(versions[:target_language_version][:properties]).to have_key(:example_sentences)
      expect(versions[:native_language_version][:properties]).not_to have_key(:example_sentences)
      expect(versions[:native_language_version][:required]).not_to include("example_sentences")
    end
  end

  describe ".rank_options (¿cómo digo?)" do
    def op(phrase, fit) = { "target_phrase" => phrase, "fit" => fit }

    it "ordena por fit (estable) y quita las loose" do
      data = { "detected_case" => "native_language", "translation_options" => [
        op("de un día para otro", "loose"), op("en cualquier momento", "close"), op("cualquier día de estos", "exact"),
        op("de un momento a otro", "close")
      ] }
      ranked, dropped = described_class.rank_options(data)
      expect(ranked["translation_options"].map { |o| o["target_phrase"] })
        .to eq([ "cualquier día de estos", "en cualquier momento", "de un momento a otro" ])
      expect(dropped).to eq([ "de un día para otro" ])
    end

    it "si todas son loose las deja (mejor algo que nada); sin fit (respuestas viejas) no toca nada" do
      all_loose = { "translation_options" => [ op("a", "loose"), op("b", "loose") ] }
      expect(described_class.rank_options(all_loose)).to eq([ all_loose, [] ])
      old = { "translation_options" => [ { "target_phrase" => "b" }, { "target_phrase" => "a" } ] }
      expect(described_class.rank_options(old)).to eq([ old, [] ])
      expect(described_class.rank_options({ "detected_case" => "target_language" })).to eq([ { "detected_case" => "target_language" }, [] ])
    end
  end
end
