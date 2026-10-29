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
end
