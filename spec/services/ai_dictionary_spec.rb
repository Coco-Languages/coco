require "rails_helper"

RSpec.describe AiDictionary do
  describe ".user_message" do
    let(:search) { { word_or_phrase: "cher", context_sentence: "C'est trop cher.", target_language: "Francés", native_language: "Español" } }

    it "nombra en inglés el idioma de cada campo" do
      message = described_class.user_message(**search, mode_hint: "meaning")

      expect(message).to start_with("word_or_phrase: cher\ncontext_sentence: C'est trop cher.\n")
      expect(message.lines.last).to match(/\Afield_languages: short_gloss\.disambiguator.* are written in French; .*native_language_version are written in Spanish\.\z/)
    end

    it "sin pestaña también (la app la trata como «¿qué quiere decir?»); en «¿cómo digo?» no" do
      expect(described_class.user_message(**search)).to include("field_languages:")
      expect(described_class.user_message(**search, mode_hint: "expression")).not_to include("field_languages:")
    end

    it "en palabras de inglés o de español no va: el mensaje queda como antes" do
      english = { word_or_phrase: "had", context_sentence: "I had my photograph taken.", target_language: "Inglés", native_language: "Español" }

      expect(described_class.user_message(**english, mode_hint: "meaning")).to eq(<<~MESSAGE.chomp)
        word_or_phrase: had
        context_sentence: I had my photograph taken.
        target_language: Inglés
        native_language: Español
        mode_hint: meaning
      MESSAGE
      expect(described_class.user_message(**search, target_language: "Español", native_language: "Francés")).not_to include("field_languages:")
    end

    it "es lo que se le manda a la IA" do
      allow(Rails.env).to receive(:test?).and_return(false)
      allow(described_class).to receive(:api_key).and_return("key")
      sent = nil
      allow(HTTParty).to receive(:post) do |*, **options|
        sent = JSON.parse(options[:body])
        double(code: 200, body: { content: [ { type: "text", text: described_class.test_data("banco").to_json } ], usage: {} }.to_json)
      end
      described_class.lookup(**search, mode_hint: "meaning")

      expect(sent["messages"]).to eq([ { "role" => "user", "content" => described_class.user_message(**search, mode_hint: "meaning") } ])
    end
  end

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
        content: [ { type: "text", text: described_class.test_data("banco").to_json } ]
      }.to_json)
      calls = 0
      allow(HTTParty).to receive(:post) { (calls += 1) == 1 ? raise(Net::ReadTimeout) : ok }

      expect(described_class.lookup(**args).data).to eq(described_class.test_data("banco"))
    end

    it "un JSON cortado (max_tokens) o fuera del schema (schema_enforcement_failed) es AiDictionary::Error, no un error de parseo" do
      %w[max_tokens schema_enforcement_failed].each do |reason|
        allow(HTTParty).to receive(:post).and_return(double(code: 200, body: {
          model: "m", stop_reason: reason, usage: {}, content: [ { type: "text", text: '{"detected_case": "targ' } ]
        }.to_json))

        expect { described_class.lookup(**args) }.to raise_error(AiDictionary::Error, /stop_reason #{reason}/)
      end
    end

    it "con esfuerzo (solo bin/compare) piensa y tiene lugar para pensar" do
      sent = nil
      allow(HTTParty).to receive(:post) do |*, **options|
        sent = JSON.parse(options[:body])
        double(code: 200, body: { stop_reason: "end_turn", usage: {}, content: [ { type: "text", text: described_class.test_data("banco").to_json } ] }.to_json)
      end
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("AI_DICTIONARY_EFFORT").and_return("medium")
      described_class.lookup(**args)

      expect(sent).to include("thinking" => { "type" => "adaptive" }, "max_tokens" => AiDictionary::MAX_TOKENS_THINKING)
      expect(sent["output_config"]["effort"]).to eq("medium")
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

    it "ordena por fit (estable), deja las loose al final y quita las repetidas" do
      data = { "detected_case" => "native_language", "translation_options" => [
        op("compensación", "loose"), op("equilibrio", "close"), op("disyuntiva", "exact"),
        op("Equilibrio ", "exact"), op("compromiso", "loose")
      ] }
      ranked, loose = described_class.rank_options(data)
      expect(ranked["translation_options"].map { |o| [ o["target_phrase"], o["fit"] ] })
        .to eq([ [ "disyuntiva", "exact" ], [ "Equilibrio ", "exact" ], [ "compensación", "loose" ], [ "compromiso", "loose" ] ])
      expect(loose).to eq([ "compensación", "compromiso" ])
    end

    it "sin fit (respuestas viejas) no toca nada" do
      old = { "translation_options" => [ { "target_phrase" => "b" }, { "target_phrase" => "a" } ] }
      expect(described_class.rank_options(old)).to eq([ old, [] ])
      expect(described_class.rank_options({ "detected_case" => "target_language" })).to eq([ { "detected_case" => "target_language" }, [] ])
    end
  end

end
