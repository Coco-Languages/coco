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

  describe ".align_example_translations" do
    def answer(target_translations, native_translations, native_sentences: nil)
      sentences = [ "Ese auto es muy rimbombante.", "Su nombre suena rimbombante." ]
      version = ->(translations, sents) { { "example_sentences" => sents.zip(translations).map { |s, t| { "sentence" => s, "translation" => t } } } }
      { "meaning" => { "target_language_version" => version.(target_translations, sentences),
                       "native_language_version" => version.(native_translations, native_sentences || sentences) } }
    end

    it "copia a la versión meta la traducción de la nativa (rimbombante: el modelo parafraseó en español)" do
      data = answer([ "Ese coche es muy llamativo.", "Su nombre suena pomposo." ], [ "That car is very flashy.", "His name sounds pompous." ])

      expect(described_class.align_example_translations(data)).to eq(2)
      expect(data.dig("meaning", "target_language_version", "example_sentences").map { |e| e["translation"] })
        .to eq([ "That car is very flashy.", "His name sounds pompous." ])
    end

    it "no toca nada si ya coinciden, ni si la oración de la versión nativa es otra" do
      same = answer([ "That car is very flashy.", "x" ], [ "That car is very flashy.", "" ])
      other = answer([ "a", "b" ], [ "A", "B" ], native_sentences: [ "Otra.", "Otra más." ])

      expect(described_class.align_example_translations(same)).to eq(0)
      expect(described_class.align_example_translations(other)).to eq(0)
      expect(other.dig("meaning", "target_language_version", "example_sentences").map { |e| e["translation"] }).to eq(%w[a b])
    end

    it "lookup lo aplica y lo anota en meta" do
      allow(Rails.env).to receive(:test?).and_return(false)
      allow(described_class).to receive(:api_key).and_return("key")
      data = answer([ "Ese coche es muy llamativo.", "Su nombre suena pomposo." ], [ "That car is very flashy.", "His name sounds pompous." ])
      allow(HTTParty).to receive(:post).and_return(double(code: 200, body: {
        model: "m", stop_reason: "end_turn", usage: {}, content: [ { type: "text", text: data.to_json } ]
      }.to_json))

      result = described_class.lookup(word_or_phrase: "rimbombante", target_language: "Spanish", native_language: "English")

      expect(result.data.dig("meaning", "target_language_version", "example_sentences", 0, "translation")).to eq("That car is very flashy.")
      expect(result.meta["aligned_example_translations"]).to eq(2)
    end
  end
end
