require "rails_helper"

# Una respuesta vacía, o de un momento en que el selector falló, no se queda para siempre
# (coco-hq, git show 203aa58:docs/auditoria-diccionario.md, A1-A3).
RSpec.describe "Respuestas que no sirven", type: :request do
  let!(:es) { create(:language, :español) }
  let!(:en) { create(:language, :inglés) }
  let(:michael) { learner }
  let(:jake) { learner }
  let(:sentence) { "Fui al banco." }
  let(:blank) { AiDictionary.test_data("x").merge("lemma" => nil, "meaning" => nil, "short_gloss" => { "translation" => "", "disambiguator" => "" }) }

  def learner
    create(:user).tap do |user|
      user.user_languages.create!(native: true, language: en)
      user.user_languages.create!(active: true, native: false, language: es)
    end
  end

  def headers(user) = { "Authorization" => "Bearer #{ApiToken.issue(user)}" }

  def search(user, word = "banco", context: sentence)
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: word, context_sentence: context }, headers: headers(user)
    JSON.parse(response.body)
  end

  def old_blank_row(user, **params)
    lookup = DictionaryLookup.new(language: es, native_language: en, params: params)
    AiResponse.create!(user: user, language: es, native_language: en, response_json: blank, meta: { "lookup_key" => lookup.lookup_key })
  end

  it "una vacía de antes no se recicla: se vuelve a preguntar" do
    old_blank_row(michael, word_or_phrase: "banco", context_sentence: sentence)
    [ michael, jake ].each { |user| expect(search(user)["response"].dig("short_gloss", "translation")).to be_present }
  end

  it "si la tuya quedó vacía y otra persona recibió una buena, te toca la buena, y queda registrada a tu nombre" do
    phrase = "Fui al banco ayer."
    mine = old_blank_row(michael, word_or_phrase: phrase, context_sentence: phrase)
    entry = michael.active_language.captured_terms.create!(term: "Fui al banco ayer", translation: "")
    mine.update!(captured_term: entry)
    good = blank.merge("short_gloss" => { "translation" => "I went to the bank yesterday.", "disambiguator" => "" })
    allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(good, {}))
    search(jake, phrase, context: phrase)

    again = search(michael, phrase, context: phrase)
    expect(again["response"].dig("short_gloss", "translation")).to eq("I went to the bank yesterday.")
    expect(AiResponse.find(again["response_id"])).to have_attributes(user: michael, captured_term: entry, source: "recycled")
    expect(entry.reload.translation).to eq("I went to the bank yesterday.")
    # y la siguiente ya es un re-clic, sin otra fila
    expect(search(michael, phrase, context: phrase)["response_id"]).to eq(again["response_id"])
    expect(AiDictionary).to have_received(:lookup).once
  end

  it "si la IA falla dos veces, no queda ni búsqueda ni entrada, y compartir no publica nada" do
    allow(AiDictionary).to receive(:lookup).and_raise(AiDictionary::Error, "vacía dos veces")
    search(michael)
    expect(response).to have_http_status(:bad_gateway)
    expect([ AiResponse.count, CapturedTerm.count, Sense.count ]).to eq([ 0, 0, 0 ])
  end

  it "un rechazo cuya respuesta falla conserva la búsqueda, el ejemplo y la entrada de antes" do
    search(michael)
    mine = search(jake)
    allow(AiDictionary).to receive(:lookup).and_raise(AiDictionary::Error, "vacía dos veces")
    expect do
      post "/api/v1/captured_terms/#{mine['captured_term']['id']}/other_sense", params: { response_id: mine["response_id"] }, headers: headers(jake)
    end.not_to change { [ AiResponse.pluck(:id), CapturedTerm.pluck(:id), SenseExample.pluck(:id) ].map(&:sort) }
    expect(response).to have_http_status(:bad_gateway)
  end

  it "si el selector falló, la próxima búsqueda le vuelve a preguntar en vez de reciclar la falla" do
    data = AiDictionary.test_data("banco")
    stored = create(:sense, text: "banco", native: en, data: Sense.target_part(data), translation: Sense.native_part(data))
    allow(SensePicker).to receive(:pick_sense).and_return([ nil, { "picker_error" => "timeout" }, nil ])
    expect(search(michael)["sense"]).to be_nil

    allow(SensePicker).to receive(:pick_sense) { |candidates:, **| [ candidates.first, { "picker_choice" => 1, "picker_candidates" => candidates.map(&:id) }, nil ] }
    expect(AiDictionary).not_to receive(:lookup)
    expect(search(jake)["sense"]["id"]).to eq(stored.id)
    expect(search(michael)["sense"]["id"]).to eq(stored.id)
  end
end
