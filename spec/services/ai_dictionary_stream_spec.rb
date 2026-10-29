require "rails_helper"

RSpec.describe AiDictionary do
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

  describe ".post_streaming" do
    def sse(type, payload) = "event: #{type}\ndata: #{payload.merge(type: type).to_json}\n\n"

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
    end
  end
end
