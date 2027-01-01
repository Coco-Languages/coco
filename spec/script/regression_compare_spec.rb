require "rails_helper"
require Rails.root.join("script/regression/comparison")

# bin/compare sin la API: los tres proveedores con la misma política, todo lo cobrado en el costo, y el tiempo que
# de verdad espera quien busca (revisión de ChatGPT de coco#144, 2026-12-31)
RSpec.describe "script/regression/comparison" do
  let(:good) { AiDictionary.test_data("mesa") }
  let(:blank) { good.merge("meaning" => nil) } # la definición vacía: no debe pasar como respuesta
  let(:spec_mesa) { { "word" => "mesa", "sentence" => "Pon los platos en la mesa.", "target" => "es", "native" => "en" } }

  def result(data, **meta)
    AiDictionary::Result.new(data, { "model" => "m", "seconds" => 2.0, "head_seconds" => 0.5 }.merge(meta.transform_keys(&:to_s)))
  end

  describe "la misma política que la app para OpenAI y Gemini" do
    [ "gpt-6.2-sol:medium", "gemini-helium:medium" ].each do |model|
      it "#{model}: una respuesta sin definición se repite una vez, y se cuenta lo que costó la primera" do
        adapter = gemini?(model) ? GeminiDictionary : OpenAiDictionary
        answers = [ result(blank, usage: { "input_tokens" => 100, "output_tokens" => 50 }),
                    result(good, usage: { "input_tokens" => 100, "output_tokens" => 60 }) ]
        allow(adapter).to receive(:lookup) { answers.shift }

        looked = compare_lookup(model, spec_mesa)
        expect(adapter).to have_received(:lookup).twice.with(hash_including(model: model_name(model), effort: "medium"))
        expect(looked.data).to eq(good)
        expect(looked.meta).to include("unusable_missing" => %w[meaning native_meaning], "unusable_seconds" => 2.0, "head_seconds" => 2.5)
        expect(total_seconds(looked.meta)).to eq(4.0)
        expect(total_tokens(billed_usages(meta: looked.meta))).to include("input" => 200, "output" => 110)
      end
    end

    it "vacía dos veces es un error que lleva lo cobrado en las dos" do
      allow(OpenAiDictionary).to receive(:lookup) { result(blank, usage: { "input_tokens" => 100, "output_tokens" => 50 }) }
      expect { compare_lookup("gpt-6.2-sol:medium", spec_mesa) }.to raise_error(AiDictionary::Error, /meaning, dos veces/) { |e|
        expect(e.usages.size).to eq(2)
      }
    end

    it "si la repetición se corta, el error lleva también la primera" do
      cut = AiDictionary::Error.new("Respuesta incompleta (finishReason MAX_TOKENS)").tap { |e| e.usages = [ { "promptTokenCount" => 9 } ] }
      calls = 0
      allow(GeminiDictionary).to receive(:lookup) { (calls += 1) == 1 ? result(blank, usage: { "promptTokenCount" => 5 }) : raise(cut) }
      expect { compare_lookup("gemini-helium:medium", spec_mesa) }.to raise_error(AiDictionary::Error) { |e|
        expect(e.usages).to eq([ { "promptTokenCount" => 5 }, { "promptTokenCount" => 9 } ])
      }
    end
  end

  describe "costo: todo lo cobrado, con el precio de cada proveedor" do
    it "cuenta la caché de cada uno a su precio" do
      anthropic = { "input_tokens" => 100, "cache_read_input_tokens" => 10_000, "cache_creation_input_tokens" => 0, "output_tokens" => 1000 }
      expect(cost("claude-sonnet-5-5", [ anthropic ])).to be_within(1e-9).of((100 * 2.0 + 10_000 * 0.10 + 1000 * 10.0) / 1e6)
      openai = { "input_tokens" => 10_100, "input_tokens_details" => { "cached_tokens" => 10_000 }, "output_tokens" => 1000 }
      expect(cost("gpt-6.2-sol:medium", [ openai ])).to be_within(1e-9).of((100 * 2.0 + 10_000 * 0.10 + 1000 * 10.0) / 1e6)
      gemini = { "promptTokenCount" => 10_100, "cachedContentTokenCount" => 10_000, "candidatesTokenCount" => 600, "thoughtsTokenCount" => 400 }
      expect(cost("gemini-helium:medium", [ gemini ])).to be_within(1e-9).of((100 * 1.5 + 10_000 * 0.075 + 1000 * 7.5) / 1e6)
    end

    it "suma la respuesta repetida y lo que traiga un error (una cortada también se paga)" do
      meta = { "usage" => { "input_tokens" => 10, "output_tokens" => 10 }, "unusable_usage" => { "input_tokens" => 10, "output_tokens" => 10 } }
      expect(billed_usages(meta: meta).size).to eq(2)
      error = AiDictionary::Error.new("cortada").tap { |e| e.usages = [ { "input_tokens" => 10, "output_tokens" => 30_000 } ] }
      expect(cost("claude-opus-5-6:medium", billed_usages(error: error))).to be_within(1e-9).of((10 * 4.0 + 30_000 * 20.0) / 1e6)
    end
  end

  describe "primero útil: lo que de verdad ve quien busca" do
    let(:native) { good.merge("detected_case" => "native_language") }

    it "en «¿cómo digo?» sin opción exact es la respuesta entera, no la cabeza que la app no pinta" do
      expect(first_useful(native, { "head_seconds" => 0.5, "seconds" => 6.0 })).to eq(6.0)
      expect(first_useful(native, { "head_seconds" => 0.5, "first_option_seconds" => 1.8, "seconds" => 6.0 })).to eq(1.8)
      expect(first_useful(native, { "head_seconds" => 0.5, "seconds" => 3.0, "unusable_seconds" => 2.0 })).to eq(5.0)
    end

    it "en «¿qué quiere decir?» es la cabeza" do
      expect(first_useful(good, { "head_seconds" => 0.5, "seconds" => 6.0 })).to eq(0.5)
    end
  end

  describe "limitación conocida" do
    it "solo si el caso dice cuál es el fallo (known_if) y no falló en nada más" do
      spec = { "known" => "la forma vista vuelve en inglés", "known_if" => "^forma vista" }
      expect(known_failure?(spec, [ 'forma vista "she had her car repaired"' ])).to be(true)
      expect(known_failure?(spec, [ 'forma vista "x"', 'gloss "glotón"' ])).to be(false)
      expect(known_failure?(spec.except("known_if"), [ 'gloss "glotón"' ])).to be(false) # sin known_if taparía cualquier cosa
      expect(known_failure?(spec, [])).to be(false)
    end
  end

  describe "tipos de fallo: no todo es un invento" do
    it "separa el significado del análisis y la redacción" do
      expect(outcome(spec_mesa, good, [ 'gloss "glotón"' ])).to eq("meaning")
      expect(outcome(spec_mesa, good, [ 'unidad "have something done"' ])).to eq("analysis")
      expect(outcome(spec_mesa, good, [ 'la seña trae "greeting"' ])).to eq("wording")
      expect(outcome(spec_mesa, good.merge("detected_case" => "unrecognizable"), [ "caso unrecognizable" ])).to eq("unknown")
    end
  end

  describe "adaptadores (streaming falso)" do
    def fragments(text) = text.chars.each_slice(23).map { |chars| chars.join.tap { |s| s.define_singleton_method(:code) { 200 } } }
    let(:args) { { word_or_phrase: "had", context_sentence: "He had his car stolen yesterday", target_language: "English", native_language: "Spanish" } }
    let(:copied) { AiDictionary.test_data("had").merge("form_translation" => "he had his car stolen") }

    it "Gemini: salta el pensamiento, pide el nivel y el schema, vacía la forma copiada como la app" do
      json = copied.to_json
      events = [ { candidates: [ { content: { parts: [ { text: "pensando", thought: true } ] } } ] },
                 { candidates: [ { content: { parts: [ { text: json[0, 60] } ] } } ] },
                 { candidates: [ { content: { parts: [ { text: json[60..] } ] }, finishReason: "STOP" } ],
                   usageMetadata: { promptTokenCount: 11_000, cachedContentTokenCount: 10_000, candidatesTokenCount: 600, thoughtsTokenCount: 400 },
                   modelVersion: "gemini-helium" } ].map { |e| "data: #{e.to_json}\r\n\r\n" }.join
      sent = nil
      allow(HTTParty).to receive(:post) do |url, **options, &block|
        sent = [ url, JSON.parse(options[:body]), options[:headers] ]
        fragments(events).each { |f| block.call(f) }
        double(code: 200)
      end
      answer = GeminiDictionary.lookup(model: "gemini-helium", effort: "medium", **args)
      expect(sent[0]).to end_with("/gemini-helium:streamGenerateContent?alt=sse")
      expect(sent[1]["generationConfig"]).to include("responseMimeType" => "application/json", "thinkingConfig" => { "thinkingLevel" => "MEDIUM" })
      expect(sent[2]).to include("x-goog-api-key")
      expect(answer.data["form_translation"]).to eq("")
      expect(answer.meta).to include("stop_reason" => "STOP", "model" => "gemini-helium")
      expect(answer.meta["head_seconds"]).to be_present
      expect(tokens(answer.meta["usage"])).to include("input" => 11_000, "read" => 10_000, "output" => 1000, "reasoning" => 400)
    end

    it "Gemini: una respuesta cortada es un error que lleva lo cobrado" do
      event = { candidates: [ { content: { parts: [ { text: '{"detected_case":' } ] }, finishReason: "MAX_TOKENS" } ],
                usageMetadata: { promptTokenCount: 11_000, candidatesTokenCount: 65_000 } }
      allow(HTTParty).to receive(:post) do |*, **, &block|
        fragments("data: #{event.to_json}\n\n").each { |f| block.call(f) }
        double(code: 200)
      end
      expect { GeminiDictionary.lookup(model: "gemini-helium", effort: "medium", **args) }
        .to raise_error(AiDictionary::Error, /MAX_TOKENS/) { |e| expect(e.usages.first["candidatesTokenCount"]).to eq(65_000) }
    end

    it "OpenAI: una respuesta cortada es un error que lleva lo cobrado" do
      events = [ { type: "response.output_text.delta", delta: '{"detected_case":' },
                 { type: "response.incomplete", response: { status: "incomplete", incomplete_details: { reason: "max_output_tokens" },
                                                            usage: { input_tokens: 11_000, output_tokens: 128_000 } } } ]
      allow(HTTParty).to receive(:post) do |*, **, &block|
        fragments(events.map { |e| "data: #{e.to_json}\n\n" }.join).each { |f| block.call(f) }
        double(code: 200)
      end
      expect { OpenAiDictionary.lookup(model: "gpt-6.2-sol", effort: "medium", **args) }
        .to raise_error(AiDictionary::Error, /max_output_tokens/) { |e| expect(e.usages.first["output_tokens"]).to eq(128_000) }
    end
  end
end
