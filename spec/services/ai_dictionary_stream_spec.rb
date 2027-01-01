require "rails_helper"

RSpec.describe AiDictionary do
  def sse(type, payload) = "event: #{type}\ndata: #{payload.merge(type: type).to_json}\n\n"

  describe ".parse_head" do
    it "espera a que la cabeza esté completa" do
      expect(AiDictionary.parse_head('{"detected_case":"target_language","analyzed_unit":null,"short_gloss":{"disamb')).to be_nil
    end

    it "la devuelve en cuanto empieza la primera clave que no es de la cabeza" do
      text = '{"detected_case":"target_language", "analyzed_unit":null,"lemma":"llevar","form_translation":"","short_gloss":{"disambiguator":"a, \\"b\\"","translation":"carry"},' \
             '"frequency_level":3,"register":["vulgar","slang"],"region":null,"understood_by":"almost_all", "other_language_name": nu'
      expect(AiDictionary.parse_head(text)).to eq(
        "detected_case" => "target_language", "analyzed_unit" => nil, "lemma" => "llevar", "form_translation" => "",
        "short_gloss" => { "disambiguator" => 'a, "b"', "translation" => "carry" },
        "frequency_level" => 3, "register" => %w[vulgar slang], "region" => nil, "understood_by" => "almost_all"
      )
    end
  end

  describe ".without_untranslated_form" do
    def form(text, sentence) = described_class.without_untranslated_form({ "form_translation" => text }, sentence)["form_translation"]

    it "vacía la forma copiada de la oración y deja las traducciones" do
      expect(form("he had his car stolen", "He had his car stolen yesterday")).to eq("")
      expect(form("le robaron el coche", "He had his car stolen yesterday")).to eq("le robaron el coche")
      expect(form("hotel", "The hotel was full")).to eq("hotel") # se escribe igual en los dos
      expect(form("", nil)).to eq("")
      expect(described_class.without_untranslated_form({ "lemma" => "a" }, "a b")).to eq("lemma" => "a")
    end

    it "la oculta en la cabeza y en la respuesta, y lo anota" do
      data = described_class.test_data("had").merge("form_translation" => "he had his car stolen")
      allow(Rails.env).to receive(:test?).and_return(false)
      allow(described_class).to receive(:post_streaming) do |_body, on_head, **|
        on_head.call(data.slice(*described_class::HEAD_KEYS))
        { "content" => [ { "type" => "text", "text" => data.to_json } ] }
      end
      heads = []
      result = described_class.lookup(word_or_phrase: "had", context_sentence: "He had his car stolen yesterday",
                                      target_language: "Inglés", native_language: "Español") { |head| heads << head }
      expect([ heads.sole["form_translation"], result.data["form_translation"] ]).to eq([ "", "" ])
      expect(result.meta["untranslated_form"]).to eq("he had his car stolen")
    end
  end

  describe "una respuesta vacía" do
    let(:good) { described_class.test_data("banco") }
    let(:blank) { good.merge("lemma" => nil, "meaning" => nil, "short_gloss" => { "translation" => "", "disambiguator" => "" }) }

    def answer_with(*answers)
      allow(Rails.env).to receive(:test?).and_return(false)
      allow(described_class).to receive(:post_streaming) do |_body, on_head, **|
        data = answers.shift
        on_head.call(data.slice(*described_class::HEAD_KEYS)) if data.is_a?(Hash)
        { "content" => [ { "type" => "text", "text" => data.to_json } ], "head_seconds" => 1.0, "model" => "m", "usage" => { "output_tokens" => 7 } }
      end
      allow(described_class).to receive(:post) { { "content" => [ { "type" => "text", "text" => answers.shift.to_json } ] } }
    end

    def ask(heads = [])
      described_class.lookup(word_or_phrase: "banco", target_language: "Español", native_language: "Inglés") { |head| heads << head }
    end

    it "se repite una vez, sin pintar la cabeza vacía, y anota lo que costó la primera" do
      answer_with(blank, good)
      result = ask(heads = [])
      expect(heads.sole.dig("short_gloss", "translation")).to be_present
      expect(result.data).to eq(good)
      expect(result.meta).to include("unusable_missing" => %w[translation], "unusable_model" => "m", "unusable_usage" => { "output_tokens" => 7 })
      expect(SearchTrace.new(AiResponse.new(response_json: good, meta: result.meta)).calls.map { |call| call[:step] }).to eq(%i[unusable full])
    end

    it "si la cabeza ya se veía, la repetición no pinta otra encima" do
      answer_with(good.merge("meaning" => nil), good)
      ask(heads = [])
      expect(heads.size).to eq(1)
    end

    it "un JSON válido que no es un objeto (null, una lista, un texto) se repite igual, y dos veces es el mismo error" do
      [ nil, [], [ 1 ], "texto", 5 ].each do |malformed|
        answer_with(malformed, good)
        expect(ask.meta["unusable_missing"]).to eq(%w[detected_case])
        answer_with(malformed, malformed, good)
        expect { ask }.to raise_error(described_class::Error, /detected_case, dos veces/)
      end
    end

    it "opciones con otra forma tampoco rompen: quedan las que sirven" do
      option = { "target_phrase" => "pastel", "fit" => "exact" }
      answer_with(good.merge("detected_case" => "native_language", "translation_options" => [ nil, 5, option ]))
      expect(ask.data["translation_options"]).to eq([ option ])
    end

    it "vacía dos veces es un error, no una tercera llamada, y lleva lo cobrado en las dos (para bin/compare)" do
      answer_with(blank, blank, good)
      expect { ask }.to raise_error(described_class::Error, /translation, dos veces/) { |e| expect(e.usages).to eq([ { "output_tokens" => 7 } ] * 2) }
    end
  end

  describe ".post_streaming" do
    it "junta el texto, avisa la cabeza una vez y arma el mensaje" do
      data = AiDictionary.test_data("llevar")
      json = data.to_json
      cut = json.index('"other_language_name"') + 5
      # con thinking, sus deltas llegan antes que el texto y se ignoran
      events = sse("message_start", message: { model: "claude-x", usage: { input_tokens: 10 } }) +
               sse("content_block_delta", delta: { type: "thinking_delta", thinking: "Hmm, llevar..." }) +
               sse("content_block_delta", delta: { type: "text_delta", text: json[0...cut] }) +
               sse("content_block_delta", delta: { type: "text_delta", text: json[cut..] }) +
               sse("message_delta", delta: { stop_reason: "end_turn" }, usage: { output_tokens: 99 })
      # los fragmentos de la red no respetan los límites de los eventos
      fragments = events.chars.each_slice(37).map { |chars| chars.join.tap { |s| s.define_singleton_method(:code) { 200 } } }
      allow(HTTParty).to receive(:post) do |*, **options, &block|
        # con gzip, Net::HTTP entrega todo el stream junto al final
        expect(options[:headers]).to include("accept-encoding" => "identity")
        fragments.each { |f| block.call(f) }
        double(code: 200)
      end

      heads = []
      message = AiDictionary.post_streaming({}, ->(head) { heads << head })

      expect(heads).to eq([ data.slice(*AiDictionary::HEAD_KEYS) ])
      expect(JSON.parse(message["content"][0]["text"])).to eq(data)
      expect(message).to include("model" => "claude-x", "stop_reason" => "end_turn")
      expect(message["usage"]).to eq("input_tokens" => 10, "output_tokens" => 99)
    end
  end

  describe "¿cómo digo?: las opciones a medida que se escriben" do
    let(:options) do
      [ [ "de repente", "close", 'Dice "de golpe" {casi}, \\ igual' ], [ "ya casi", "exact", "Nota" ] ].map do |phrase, fit, note|
        { "target_phrase" => phrase, "native_translation" => "suddenly", "fit" => fit, "usage_note_target_lang" => note,
          "usage_note_native_lang" => "Note", "frequency_level" => 3, "registers" => [ "neutral" ], "region" => "", "sentence_in_target" => "" }
      end
    end
    let(:data) { AiDictionary.test_data("any day now").merge("detected_case" => "native_language", "translation_options" => options, "meaning" => nil) }

    it "cada opción sale en cuanto se sabe su fit, y luego completa" do
      json = data.to_json
      states = (0..json.size).map { |n| AiDictionary.partial_options(json[0...n]) }.chunk_while { |a, b| a == b }.map(&:first)
      short = options.map { |op| op.slice("target_phrase", "native_translation", "fit") }
      expect(states).to eq([ [], [ short[0] ], [ options[0] ], [ options[0], short[1] ], options ])
    end

    it "la cabeza espera a la primera opción exact; las close y loose no se adelantan (una exact posterior las movería)" do
      events = data.to_json.chars.each_slice(5).map { |chars| sse("content_block_delta", delta: { type: "text_delta", text: chars.join }) }
      allow(HTTParty).to receive(:post) do |*, **, &block|
        events.each { |e| block.call(e.tap { |s| s.define_singleton_method(:code) { 200 } }) }
        double(code: 200)
      end
      heads = []
      message = AiDictionary.post_streaming({}, ->(head) { heads << head })
      expect(heads.map { |h| h["translation_options"].map { |op| op["target_phrase"] } })
        .to eq([ [ "ya casi" ], [ "ya casi" ] ]) # en cuanto se sabe su fit, y completa
      expect(message).to include("head_seconds", "first_option_seconds")

      options.last["fit"] = "loose"
      heads.clear
      events.replace(data.to_json.chars.each_slice(5).map { |chars| sse("content_block_delta", delta: { type: "text_delta", text: chars.join }) })
      expect(AiDictionary.post_streaming({}, ->(head) { heads << head })).not_to include("first_option_seconds")
      expect(heads).to be_empty
    end
  end

  describe "OUTPUT_SCHEMA" do
    def unions(node)
      case node
      when Hash then (node.key?(:anyOf) || node[:type].is_a?(Array) ? 1 : 0) + node.values.sum { |v| unions(v) }
      when Array then node.sum { |v| unions(v) }
      else 0
      end
    end

    it "no pasa el límite de parámetros con anyOf de la API (un 400 en cada búsqueda)" do
      expect(unions(AiDictionary::OUTPUT_SCHEMA)).to be <= AiDictionary::UNION_LIMIT
    end
  end

  describe ".thinking_config" do
    it "apaga el thinking como lo acepta cada modelo" do
      expect(AiDictionary.thinking_config("claude-sonnet-5-5")).to eq(type: "between_tools")
      expect(AiDictionary.thinking_config("claude-sonnet-5")).to eq(type: "disabled")
      expect(AiDictionary.thinking_config("claude-haiku-5-5")).to eq(type: "disabled")
      expect(AiDictionary.thinking_config("claude-opus-5-5")).to be_nil
      expect(AiDictionary.thinking_config("claude-haiku-4-5")).to be_nil
      # piensan siempre: mandar "disabled" o "between_tools" da 400
      expect(AiDictionary.thinking_config("claude-sonnet-5-6")).to be_nil
      expect(AiDictionary.thinking_config("claude-opus-5-6")).to be_nil
    end
  end
end
