require "rails_helper"

RSpec.describe SearchTrace do
  def trace(meta)
    described_class.new(AiResponse.new(meta: meta, created_at: Time.current))
  end

  it "lee el camino de meta" do
    expect(trace("recycled_from" => 1, "model" => "claude-sonnet-5-5").path).to eq(:recycled)
    expect(trace("reused_sense" => true).path).to eq(:reused)
    expect(trace("reused_sense" => true, "translator_model" => "claude-haiku-5-5").path).to eq(:reused_translated)
    expect(trace("late_picker_choice" => 2).path).to eq(:late_pick)
    expect(trace("model" => "claude-sonnet-5-5").path).to eq(:no_sense)
  end

  it "suma las llamadas que hubo (una reciclada no llamó a nadie)" do
    t = trace("picker_model" => "claude-haiku-5-5", "picker_seconds" => 0.8, "model" => "claude-sonnet-5-5", "seconds" => 4.25,
              "usage" => { "input_tokens" => 10, "output_tokens" => 20 })
    expect(t.calls.map { |c| [ c[:step], c[:model] ] }).to eq([ [ :picker, "haiku-5-5" ], [ :full, "sonnet-5-5" ] ])
    expect(t.seconds).to eq(5.1)
    expect(trace("recycled_from" => 1, "model" => "claude-sonnet-5-5", "seconds" => 4).calls).to be_empty
  end
end

RSpec.describe SearchTrace, "#flags" do
  let(:term) { CapturedTerm.new(term: "correr", form: "corriste") }

  def trace(meta, answer = {})
    SearchTrace.new(AiResponse.new(meta: meta, response_json: answer, captured_term: term, created_at: Time.current))
  end

  def target(primary_meaning = "moverse rápido con las piernas", lemma: "correr")
    { "detected_case" => "target_language", "lemma" => lemma,
      "short_gloss" => { "translation" => "run", "disambiguator" => "ir muy deprisa" },
      "meaning" => { "target_language_version" => { "primary_meaning" => primary_meaning },
                     "native_language_version" => { "primary_meaning" => "to move fast on foot" } } }
  end

  it "una búsqueda sana no tiene marcas" do
    term.sense_id = 1
    expect(trace({ "searched_term" => "corriste", "context_sentence" => "Corriste mucho." }, target).flags).to eq([])
  end

  it "marca el selector caído y el gloss lento" do
    term.sense_id = 1
    expect(trace({ "picker_error" => "Net::ReadTimeout", "head_seconds" => 6.2 }, target).flags).to eq(%i[picker_error slow_head])
  end

  it "separa el texto arreglado al leer del que el usuario todavía ve con escapes" do
    term.sense_id = 1
    expect(trace({ "repaired_text" => true }, target).flags).to eq([ :repaired_text ])
    expect(trace({ "loose_options" => [ "de un día para otro" ] }, target).flags).to eq([ :loose_options ])
    expect(trace({ "untranslated_form" => "he had his car stolen" }, target).flags).to eq([ :untranslated_form ])
    expect(trace({ "dropped_options" => [ "de un día para otro" ] }, target).flags).to eq([ :loose_options ]) # las de antes
    expect(trace({}, target('la opci\\u00f3n')).flags).to eq([ :garbled_text ])
    expect(trace({ "repaired_text" => true }, target('la opci\\u00f3n')).flags).to eq([ :garbled_text ])
  end

  it "marca letras de ningún idioma ofrecido: una forma de acentos rotos que AiText todavía no conoce" do
    term.sense_id = 1
    expect(trace({ "repaired_text" => true }, target("el más común, naïve, über")).flags).to eq([ :repaired_text ])
    expect(trace({}, target("muy comŗn")).flags).to eq([ :foreign_letters ])
    expect(trace({}, target("muy común").merge("analyzed_unit" => "Dvořák")).flags).to eq([])
  end

  it "marca una palabra suelta con oración que quedó sin acepción, pero no una frase ni sin oración" do
    expect(trace({ "searched_term" => "corriste", "context_sentence" => "Corriste mucho." }, target).flags).to eq([ :no_sense ])
    expect(trace({ "searched_term" => "corriste" }, target).flags).to eq([])
    expect(trace({ "searched_term" => "qué onda", "context_sentence" => "¿Qué onda?" }, target).flags).to eq([])
    expect(trace({ "searched_term" => "run", "context_sentence" => "x" }, { "detected_case" => "native_language", "translation_options" => [ { "target_phrase" => "correr" } ] }).flags).to eq([])
  end

  it "marca una respuesta guardada sin traducción" do
    blank = { "detected_case" => "target_language", "lemma" => nil, "short_gloss" => { "translation" => "", "disambiguator" => "" }, "meaning" => nil }
    expect(trace({}, blank).flags).to eq([ :unusable_answer ])
  end

  it "marca la definición que usa la palabra o la forma, como palabra entera" do
    term.sense_id = 1
    expect(trace({ "searched_term" => "corriste" }, target("Acción de Correr deprisa")).flags).to eq([ :uses_word ])
    expect(trace({ "searched_term" => "corriste" }, target("dijo que corriste")).flags).to eq([ :uses_word ])
    expect(trace({ "searched_term" => "corriste" }, target("el corredor se mueve")).flags).to eq([])
  end

  it "marca la definición que delata una expresión, en cualquiera de las dos versiones" do
    term.sense_id = 1
    leaky = target("Sentir que algo malo va a pasar. Se usa con 'dar' ('me da mala espina').").merge("lemma" => "tener mala espina")
    expect(trace({ "searched_term" => "mala espina" }, leaky).flags).to eq([ :uses_word ])
    native = target("Sentir, sin pruebas claras, que algo malo va a pasar.").merge("lemma" => "tener mala espina")
    native["meaning"]["native_language_version"] = { "primary_meaning" => "To sense trouble ('me da mala espina')." }
    expect(trace({ "searched_term" => "mala espina" }, native).flags).to eq([ :uses_word ])
    native["meaning"]["native_language_version"] = { "primary_meaning" => "To sense trouble without clear proof." }
    expect(trace({ "searched_term" => "mala espina" }, native).flags).to eq([])
  end

  it "marca la entrada duplicada que le pasa el controlador" do
    term.sense_id = 1
    expect(trace({}, target).flags(duplicate: true)).to eq([ :duplicate_entry ])
  end
end
