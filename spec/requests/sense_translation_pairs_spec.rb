require "rails_helper"

# example_translations va por posición con los ejemplos de la acepción. Una traducción que venga de otra
# respuesta, o de otra acepción que se fusiona, traduce OTRAS oraciones: enseñaría un par falso
# (Michael, revisión de coco#114, 2026-12-26).
RSpec.describe "Cada ejemplo con su propia traducción", type: :request do
  let(:user_language) { create(:user_language, :student) }
  let(:lang) { user_language.language }
  let!(:english) { create(:language, :inglés) }
  let(:french) { create(:language, :francés) }
  let(:canonical) { [ "Corro todos los días.", "El perro corre." ] }

  before { user_language.user.user_languages.create!(native: true, language: english) }

  def french_user(email = "fr@example.com")
    other = create(:user, email: email)
    other.user_languages.create!(active: true, native: false, language: lang)
    other.user_languages.create!(native: true, language: french)
    { "Authorization" => "Bearer #{ApiToken.issue(other)}" }
  end

  def search(word, context, as:)
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: word, context_sentence: context }, headers: as
  end

  # la llamada completa escribe sus propios ejemplos: otras oraciones, tantas como la acepción
  def ai_writes_other_examples
    allow(AiDictionary).to receive(:lookup) do |word_or_phrase:, **|
      data = AiDictionary.test_data(word_or_phrase).merge("lemma" => "correr", "analyzed_unit" => nil)
      data["meaning"].each_value do |version|
        version["example_sentences"] = [ { "sentence" => "Corrió a casa.", "translation" => "Il a couru chez lui." },
                                         { "sentence" => "No corras.", "translation" => "Ne cours pas." } ]
      end
      AiDictionary::Result.new(data, { "model" => "test-model" })
    end
  end

  def picker_chooses_first
    allow(SensePicker).to receive(:pick_sense) do |candidates:, **|
      [ candidates.first, { "picker_choice" => 1, "picker_candidates" => candidates.map(&:id) } ]
    end
  end

  def sense_with(examples, translations, native: english)
    create(:sense, language: lang, text: "correr", native: native,
                   data: { "meaning" => { "target_language_version" => { "primary_meaning" => "Moverse rápido.",
                                                                          "example_sentences" => examples.map { |s| { "sentence" => s } } } } },
                   translation: { "gloss_translation" => "run", "example_translations" => translations })
  end

  let!(:sense) { sense_with(canonical, [ "I run every day.", "The dog runs." ]) }

  # el traductor de prueba devuelve "[fr] <la oración que tradujo>": así se ve qué par quedó
  def french_pairs(of = sense)
    of.reload.data_for("correr", french).dig("meaning", "target_language_version", "example_sentences").map(&:values)
  end
  let(:right_pairs) { canonical.map { |sentence| [ sentence, "[fr] #{sentence}" ] } }

  it "el selector tardío: se traducen los ejemplos de la acepción, no se copian los de la respuesta nueva" do
    ai_writes_other_examples
    picker_chooses_first

    search("corrió", "El perro corrió.", as: french_user) # "corrió" todavía no está ligada a "correr"
    expect(Sense.count).to eq(1)
    expect(french_pairs).to eq(right_pairs)
    expect(AiResponse.last.meta).to include("late_picker_choice" => 1, "translator_model" => "test",
                                            "translator_prompt" => SenseTranslator::PROMPT_FINGERPRINT)
  end

  [ [ "el selector tardío", "corrió" ], [ "el selector", "correr" ] ].each do |name, word|
    it "#{name} con el traductor caído: no se guarda nada, se ve la respuesta nueva entera y la próxima búsqueda traduce" do
      ai_writes_other_examples
      picker_chooses_first
      allow(SenseTranslator).to receive(:translate).and_raise("overloaded")

      search(word, "Quiero #{word} hoy.", as: french_user)
      expect(sense.translations.pluck(:native_language_id)).to eq([ english.id ])
      response = AiResponse.last
      expect(response.meta["sense_id"]).to eq(sense.id)
      expect(response.answer.dig("meaning", "target_language_version", "example_sentences").map(&:values))
        .to eq([ [ "Corrió a casa.", "Il a couru chez lui." ], [ "No corras.", "Ne cours pas." ] ])

      allow(SenseTranslator).to receive(:translate).and_call_original
      search(word, "Mañana voy a #{word}.", as: french_user("fr2@example.com"))
      expect(french_pairs).to eq(right_pairs)
    end
  end

  # Auditoría del 26/12: la extensión enseñaba el texto nuevo y la página, el guardado, sin poder rechazarlo
  describe "la búsqueda acaba en una acepción guardada después de la llamada completa" do
    let(:learner) { french_user }

    def shown(answer) = answer.deep_stringify_keys.slice("short_gloss", "meaning")

    before do
      ai_writes_other_examples
      picker_chooses_first
    end

    it "la extensión recibe lo mismo que la página de la palabra" do
      search("corrió", "El perro corrió.", as: learner)
      expect(shown(json[:response])).to eq(shown(AiResponse.last.answer))
      expect(json.dig(:response, :short_gloss, :translation)).to start_with("[fr]")
      expect(CapturedTerm.last.translation).to include("[fr]") # y la lista
    end

    it "se puede rechazar: nace otra acepción y la guardada no cambia" do
      search("corrió", "El perro corrió.", as: learner)
      expect(json[:sense][:rejectable]).to be(true)
      stored = sense.reload.data

      allow(SensePicker).to receive(:same_sense?).and_return(false)
      post "/api/v1/captured_terms/#{json[:captured_term][:id]}/other_sense", params: { response_id: json[:response_id] }, headers: learner
      expect(json[:sense]).to include(id: Sense.last.id, rejectable: false)
      expect(Sense.last).not_to eq(sense)
      expect(sense.reload.data).to eq(stored)
    end

    it "con el traductor caído también se puede rechazar" do
      allow(SenseTranslator).to receive(:translate).and_raise("overloaded")
      search("correr", "Quiero correr hoy.", as: learner)
      expect(json[:sense][:rejectable]).to be(true)
      expect(shown(json[:response])).to eq(shown(AiResponse.last.answer))
    end
  end

  it "una acepción recién nacida no se puede rechazar" do
    ai_writes_other_examples
    allow(SensePicker).to receive(:pick_sense) { |candidates:, **| [ nil, { "picker_choice" => 0, "picker_candidates" => candidates.map(&:id) } ] }
    search("correr", "Quiero correr hoy.", as: french_user)
    expect(Sense.last).not_to eq(sense)
    expect(json[:sense][:rejectable]).to be(false)
  end

  describe "al fusionar" do
    let(:duplicate) { sense_with([ "Corrió a casa.", "No corras." ], [ "Il a couru chez lui.", "Ne cours pas." ], native: french) }

    before { allow(SensePicker).to receive(:find_duplicate).and_return(1) }

    it "los nativos que faltan se traducen con los ejemplos de la que queda, y la duplicada guarda los suyos" do
      SenseDedupeJob.perform_now(duplicate.id)
      expect(duplicate.reload.merged_into).to eq(sense)
      expect(french_pairs).to eq(right_pairs)
      expect(duplicate.translation_for(french).data["example_translations"]).to eq([ "Il a couru chez lui.", "Ne cours pas." ])
    end

    it "si el traductor falla, la fusión se queda y no se copia ningún par ajeno" do
      allow(SenseTranslator).to receive(:translate).and_raise("overloaded")
      SenseDedupeJob.perform_now(duplicate.id)
      expect(duplicate.reload.merged_into).to eq(sense)
      expect(sense.translations.pluck(:native_language_id)).to eq([ english.id ])
    end
  end

  it "si la acepción cambia mientras se traduce, esa traducción no se guarda" do
    allow(SenseTranslator).to receive(:translate).and_wrap_original do |original, *args|
      original.call(*args).tap { Sense.find(sense.id).update!(data: { "otra" => true }) }
    end
    expect { SenseTranslator.ensure!(sense, french) }.to raise_error(Sense::TranslationMismatch)
    expect(sense.translations.pluck(:native_language_id)).not_to include(french.id)
  end

  # La regla vive en el modelo: ningún camino puede guardar una traducción de otro texto
  describe "Sense" do
    let(:other) { sense_with([ "Corrió a casa.", "No corras." ], [ "He ran home.", "Don't run." ]) }
    let(:native_data) { { "gloss_translation" => "courir", "example_translations" => %w[uno dos] } }

    it "rechaza una traducción hecha de otro texto, o a la que le falta un ejemplo" do
      expect { sense.translate!(french, native_data, of: other.data) }.to raise_error(Sense::TranslationMismatch, /otro texto/)
      expect { sense.translate!(french, native_data.merge("example_translations" => [ "uno" ]), of: sense.data) }.to raise_error(Sense::TranslationMismatch, /por ejemplo/)
      expect { sense.translations.sole.update!(sense: other) }.to raise_error(ActiveRecord::ReadonlyAttributeError)
    end

    it "si cambia el texto, sus traducciones se van; si solo cambia la banda, se quedan" do
      sense.update!(data: sense.data.merge("frequency_level" => 3))
      expect(sense.translations.count).to eq(1)
      sense.update!(data: other.data)
      expect(sense.translations.reload).to be_empty
    end

    it "el texto y sus traducciones se cambian juntos, o nada" do
      before = sense.data
      expect { sense.rewrite!(data: other.data, translations: { english.id => { "example_translations" => [ "solo una" ] } }) }.to raise_error(Sense::TranslationMismatch)
      expect([ sense.reload.data, sense.translations.count ]).to eq([ before, 1 ])
      sense.rewrite!(data: other.data, translations: { english.id => native_data })
      expect(sense.reload.translations.sole.data).to eq(native_data)
    end
  end
end
