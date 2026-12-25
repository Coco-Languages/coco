require "rails_helper"
require Rails.root.join("script/regression/orders")
require Rails.root.join("script/regression/checks")
Dir[Rails.root.join("script/regression/orders/*.rb")].sort.each { |file| require file }

RSpec.describe Orders do
  def unions(node)
    case node
    when Hash then (node.key?(:anyOf) || node[:type].is_a?(Array) ? 1 : 0) + node.values.sum { |v| unions(v) }
    when Array then node.sum { |v| unions(v) }
    else 0
    end
  end

  # un pedazo cada n caracteres, a 0.1 s
  def arrivals(json, size = 7) = (1..(json.size / size.to_f).ceil).map { |i| [ i / 10.0, json[0, i * size] ] }

  it "cada orden trae todos los campos de la app, en un schema que la API acepta y con un prompt que se arma" do
    Orders::ALL.each_value do |order|
      expect(order.schema[:properties].keys).to include(*AiDictionary::OUTPUT_SCHEMA[:properties].keys)
      expect(order.schema[:required]).to eq(order.schema[:properties].keys.map(&:to_s))
      expect(unions(order.schema)).to be <= AiDictionary::UNION_LIMIT
      expect(order.prompt_for(AiDictionary::SYSTEM_PROMPT, target_language: "Francés", native_language: "Español")).to include("LANGUAGE NOTES")
      # la app corta la cabeza al empezar other_language_name: todo lo de la cabeza va antes
      keys = order.schema[:properties].keys.map(&:to_s)
      expect(keys.first(keys.index("other_language_name"))).to include(*AiDictionary::HEAD_KEYS)
    end
  end

  it "«hoy» es la app tal cual" do
    expect(Orders::ALL["hoy"].schema).to eq(AiDictionary::OUTPUT_SCHEMA)
    expect(Orders::ALL["hoy"].prompt.call("x")).to eq("x")
  end

  it "«sin-linea» manda el mensaje de la app sin la línea de los idiomas, y nada más" do
    search = { word_or_phrase: "cher", context_sentence: "C'est cher.", target_language: "Francés", native_language: "Español", mode_hint: "meaning" }
    sent = AiDictionary.user_message(**search)
    expect(sent).to include("field_languages:")
    expect(Orders::ALL["sin-linea"].message_for(sent, search)).to eq(sent.lines[0..-2].join.chomp)
    expect(Orders::ALL["traduccion-interpretacion"].message_for(sent, search)).to eq("#{sent}\nsentence_meaning is written in French.")
  end

  it "en palabras de inglés y de español, B manda el mismo mensaje que la app" do
    search = { word_or_phrase: "son", context_sentence: "Son altos.", target_language: "Español", native_language: "Inglés", mode_hint: "meaning" }
    sent = AiDictionary.user_message(**search)
    expect(Orders::ALL["traduccion-interpretacion"].message_for(sent, search)).to eq(sent)
  end

  describe "experimento 3 (B2 y B3)" do
    let(:search) { { word_or_phrase: "cher", context_sentence: "C'est cher.", target_language: "Francés", native_language: "Español", mode_hint: "meaning" } }
    let(:b) { Orders::ALL["traduccion-interpretacion"] }
    let(:b2) { Orders::ALL["sentido-amplio"] }
    let(:b3) { Orders::ALL["usos-primero"] }
    let(:prompts) { [ b, b2, b3 ].map { |order| order.prompt_for(AiDictionary::SYSTEM_PROMPT, search) } }

    it "B2 manda los mismos campos y el mismo mensaje que B: solo cambian las reglas, y no quedan las viejas" do
      sent = AiDictionary.user_message(**search)
      expect(b2.schema).to eq(b.schema)
      expect(b2.message_for(sent, search)).to eq(b.message_for(sent, search))
      expect(prompts[1]).to include("AS BROAD AS IT STAYS PRECISE")
      expect(prompts[1]).not_to match(/WHAT IT MEANS IS NOT|even close\s+or very common|tells this sense apart|meaning and no other/)
      expect(prompts[1].size).to be < prompts[0].size
    end

    it "B3 es B2 más los usos relacionados, justo antes de la seña" do
      expect(prompts[2].sub(Orders::RELATED_USES, "")).to eq(prompts[1])
      keys = b3.schema[:properties].keys
      expect(keys - [ :related_uses ]).to eq(b2.schema[:properties].keys)
      expect(keys[keys.index(:related_uses) + 1]).to eq(:short_gloss)
      expect(b3.message_for("x", search)).to eq("x\nsentence_meaning and related_uses are written in French.")
    end

    it "los casos nuevos no salen en ningún otro lado: ni palabra ni lema" do
      read = ->(file) { YAML.load_file(Rails.root.join("script/regression/#{file}.yml")) }
      fresh, seen = read.("cases_order").partition { |c| c["set"] == "amplio" }
      names = ->(c) { [ c["word"], *Array(c["lemma"]) ].map(&:downcase) }
      expect(fresh.flat_map(&names) & (seen + read.("cases")).flat_map(&names)).to be_empty
      expect(fresh.filter_map { |c| c["pair"] }.tally.values).to all(eq(2))
      expect(fresh.reject { |c| c["kind"] == "corriente" }).to all(satisfy { |c| c["required"] })
    end
  end

  it "Offsets dice dónde termina cada valor, también a medias y con llaves y comillas en el texto" do
    json = '{"a": "l\"a} [", "b": [{"c": 1, "d": null}, {"c": 12}], "e": {}}'
    ends = Orders::Offsets.of(json)
    expect(ends.transform_values { |n| json[0, n][-3..] }).to eq(
      "a" => ' ["', "b.0.c" => ": 1", "b.0.d" => "ull", "b.0" => "ll}", "b.1.c" => " 12", "b.1" => "12}", "b" => "2}]", "e" => " {}"
    )
    expect(Orders::Offsets.of(json[0, 40])).to include("a", "b.0.c").and(satisfy { |e| !e.key?("b") })
  end

  describe ".milestones" do
    let(:data) { AiDictionary.test_data("ir").merge("form_translation" => "I went", "register" => [ "vulgar" ]) }

    it "¿qué quiere decir?: hoy, la frase sale con la cabeza y su aviso" do
      times = Orders.milestones(Orders::ALL["hoy"], arrivals(data.to_json))
      expect(times["first"]).to eq(times["gloss"]).and eq(times["warning"])
    end

    it "una frase que la app no enseña no es lo primero útil: cuenta la seña" do
      b2 = Orders::ALL["sentido-amplio"]
      keys = b2.schema[:properties].keys.map(&:to_s)
      written = data.merge("sentence_meaning" => "x" * 90, "analyzed_unit" => "had his car stolen", "lemma" => "have something done", "form_translation" => "le robaron el coche").slice(*keys).sort_by { |k, _| keys.index(k) }.to_h
      times = ->(answer, sentence) { Orders.milestones(b2, arrivals(answer.to_json), { word_or_phrase: "had", context_sentence: sentence }) }

      shown = times.(written, "He had his car stolen.")
      expect(shown["first"]).to be < shown["gloss"]
      copied = times.(written.merge("form_translation" => "had his car stolen"), "He had his car stolen.") # coco#112 la oculta
      expect(copied["first"]).to eq(copied["gloss"])
    end

    it "¿cómo digo?: la primera exact, y si su aviso llegó después" do
      option = ->(fit) { { "target_phrase" => "me vale", "native_translation" => "x", "fit" => fit, "usage_note_target_lang" => "n" * 90, "registers" => [ "vulgar" ], "region" => "" } }
      native = data.merge("detected_case" => "native_language", "form_translation" => "", "translation_options" => [ option.("close"), option.("exact") ])
      times = Orders.milestones(Orders::ALL["hoy"], arrivals(native.to_json))
      expect(times["warning"]).to be > times["first"] + 1
      expect(times).not_to include("waited")

      native["translation_options"].pop
      expect(Orders.milestones(Orders::ALL["hoy"], arrivals(native.to_json))).to include("waited" => true)
    end
  end

  it "arrivals arma el texto aunque la red corte un acento por la mitad" do
    event = "event: content_block_delta\ndata: #{{ delta: { type: "text_delta", text: "él" } }.to_json}\n\n"
    cut = event.b.index("\xC3".b) + 1
    fragments = [ [ 0.1, event.b[0...cut] ], [ 0.2, event.b[cut..] ], [ 0.3, event ] ]
    expect(Orders.arrivals(fragments)).to eq([ [ 0.2, "él" ], [ 0.3, "élél" ] ])
  end
end
