require "rails_helper"

# Consultar sin capturar, y capturar encima de una consulta. El camino completo (reciclar, acepciones,
# traducción, fusión) desde las dos puertas está en spec/requests (senses, ai_dictionary, lemmas).
RSpec.describe DictionaryLookup do
  let!(:es) { create(:language, :español) }
  let!(:en) { create(:language, :inglés) }
  let(:michael) { create(:user) }
  let(:javier) { create(:user) }
  let(:sentence) { "Fui al banco a sacar dinero." }

  def lookup(word = "banco", context: sentence, user: michael, **options)
    described_class.new(language: es, native_language: en, user: user,
                        params: { word_or_phrase: word, context_sentence: context }).call(**options)
  end

  def capture(word = "banco", context: sentence, user: michael)
    user_language = user.user_languages.find_or_create_by!(language: es, active: true)
    CaptureSearch.new(user_language: user_language, native_language: en,
                      params: { word_or_phrase: word, context_sentence: context }).call
  end

  def picker_picks_first
    allow(SensePicker).to receive(:pick_sense) do |candidates:, **|
      [ candidates.first, { "picker_model" => "haiku", "picker_choice" => 1, "picker_candidates" => candidates.map(&:id) } ]
    end
  end

  it "deja la acepción, el ejemplo y el registro, sin nada en el recorrido de quien consulta" do
    answer = lookup
    expect(answer).to have_attributes(sense: Sense.last, own: false)
    expect(answer.response).to have_attributes(user: michael, language: es, native_language: en, captured_term: nil,
                                               source: "generated", origin_response: nil)
    expect(answer.response.meta).to include("prompt" => AiDictionary::PROMPT_FINGERPRINT, "sense_id" => answer.sense.id)
    expect(SenseExample.last).to have_attributes(sentence: sentence, user: michael, ai_response: answer.response)
    expect([ CapturedTerm.count, Flashcard.count ]).to eq([ 0, 0 ])
  end

  it "la consulta de uno la recicla la búsqueda de otro, con su propia entrada y la misma acepción" do
    shared = lookup
    expect(AiDictionary).not_to receive(:lookup)
    result = capture(user: javier)
    expect(result.term).to have_attributes(user: javier, sense: shared.sense, state: "captured")
    expect(result.response).to have_attributes(user: javier, captured_term: result.term, source: "sense",
                                               origin_response: shared.response)
    expect(shared.response.reload.captured_term_id).to be_nil
  end

  it "consultar dos veces lo mismo deja un registro; capturarlo después lo hace tuyo" do
    first = lookup
    expect(lookup).to have_attributes(own: true, response: first.response)
    result = capture
    expect(result.response).to eq(first.response)
    expect(result.term.ai_responses).to eq([ first.response ]) # times_seen: 1, no 2
    expect([ AiResponse.count, SenseExample.count ]).to eq([ 1, 1 ])
  end

  it "la misma palabra explicada en otro idioma es otra consulta, con su propio registro" do
    first = lookup
    fr = create(:language, :francés)
    other = described_class.new(language: es, native_language: fr, user: michael,
                                params: { word_or_phrase: "banco", context_sentence: sentence }).call
    expect(other.response).not_to eq(first.response)
    expect(other).to have_attributes(sense: first.sense)
    expect(other.response).to have_attributes(native_language: fr, source: "sense", origin: first.response)
    expect(other.response.meta).to include("translator_model", "translator_prompt" => SenseTranslator::PROMPT_FINGERPRINT)
  end

  it "consultar para un amigo algo que ya tienes no cambia tu entrada" do
    term = capture.term
    term.state_discarded!
    expect { lookup }.not_to change { [ term.reload.attributes, term.ai_responses.count ] }
    expect { lookup(context: "Otro banco.") }.not_to change { [ term.reload.attributes, term.ai_responses.count ] }
  end

  it "que otra persona llegue a otra acepción en la misma oración no mueve la tuya" do
    mine = capture
    other = create(:sense, text: "banco", native: en, translation: Sense.native_part(mine.data), data: Sense.target_part(mine.data))
    AiResponse.create!(user: javier, language: es, source: "sense", response_json: mine.data, created_at: 1.minute.from_now,
                       meta: mine.response.meta.merge("sense_id" => other.id, "reused_sense" => true))
    expect(capture).to have_attributes(term: mine.term, response: mine.response)

    # tu propia búsqueda sí apunta a otra acepción que su entrada: la entrada nueva tiene su propia respuesta
    mine.response.update!(meta: mine.response.meta.merge("sense_id" => other.id))
    again = capture
    expect(again.term).to have_attributes(sense: other)
    expect(again.term).not_to eq(mine.term)
    expect(again.term.ai_responses).to eq([ again.response ])
  end

  it "la acepción nueva se revisa (fusión) después de guardar la entrada" do
    entries = nil
    allow(SenseDedupeJob).to receive(:perform_later) { entries = CapturedTerm.count }
    capture
    expect(entries).to eq(1)
  end

  it "sin usuario también contesta, y su oración no se vuelve ejemplo" do
    answer = lookup(user: nil)
    expect(answer.response).to have_attributes(user: nil, captured_term: nil)
    expect(SenseExample.count).to eq(0)
  end

  describe "procedencia" do
    it "reciclada de una reciclada: apunta a la que se generó y conserva su modelo y prompt" do
      original = lookup(context: nil).response
      original.update!(meta: original.meta.merge("model" => "sonnet-x"))
      lookup(context: nil, user: javier)
      third = lookup(context: nil, user: create(:user)).response
      expect(third).to have_attributes(source: "recycled", origin: original)
      expect(third.meta).to include("origin_model" => "sonnet-x", "origin_prompt" => AiDictionary::PROMPT_FINGERPRINT)

      original.destroy!
      expect(third.reload.origin).to be_nil
      expect(third.meta).to include("origin_model" => "sonnet-x")
    end

    it "acepción elegida en otra oración: apunta a la respuesta con la que nació" do
      original = lookup
      picker_picks_first
      answer = lookup(context: "El banco abre a las nueve.")
      expect(answer.response).to have_attributes(source: "sense", origin: original.response)
      expect(answer.response.meta).to include("picker_prompt" => SensePicker::PICK_SENSE_PROMPT_FINGERPRINT)
    end

    it "si la que creó la acepción se borró, no se le atribuye a otra" do
      original = lookup
      original.response.destroy!
      AiResponse.create!(user: javier, language: es, response_json: {}, meta: { "sense_id" => original.sense.id }, created_at: 1.hour.from_now)
      expect(original.sense.origin_response).to be_nil
    end
  end
end
