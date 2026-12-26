require "rails_helper"

# Una carta, un reporte y un rechazo son de UNA búsqueda, la que tenías delante, aunque la entrada tenga
# varias (coco-hq/docs/auditoria-diccionario.md, B2-B5 y E2).
RSpec.describe "La búsqueda exacta", type: :request do
  let!(:es) { create(:language, :español) }
  let!(:en) { create(:language, :inglés) }
  let(:michael) { learner }
  let(:jake) { learner }

  def learner
    create(:user, password: "secreto123").tap do |user|
      user.user_languages.create!(native: true, language: en)
      user.user_languages.create!(active: true, native: false, language: es)
    end
  end

  def headers(user = michael) = { "Authorization" => "Bearer #{ApiToken.issue(user)}" }
  def json = JSON.parse(response.body)
  def login(user = michael) = post("/entrar", params: { email: user.email, password: "secreto123" })

  def ai(data) = allow(AiDictionary).to(receive(:lookup) { AiDictionary::Result.new(data.deep_dup, { "model" => "m" }) })

  def pick_first
    allow(SensePicker).to receive(:pick_sense) { |candidates:, **| [ candidates.first, { "picker_choice" => 1, "picker_candidates" => candidates.map(&:id) }, nil ] }
  end

  def search(word = "banco", user: michael, sentence: nil, **params)
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: word, context_sentence: sentence, **params }, headers: headers(user)
    json
  end

  def meaning(translation, hint, definition)
    AiDictionary.test_data("banco").deep_merge(
      "short_gloss" => { "translation" => translation, "disambiguator" => hint }, "meaning" => { "target_language_version" => { "primary_meaning" => definition } })
  end

  def options(*list)
    AiDictionary.test_data("x").merge(
      "detected_case" => "native_language", "lemma" => nil, "meaning" => nil,
      "translation_options" => list.map { |phrase, region, note| { "target_phrase" => phrase, "native_translation" => "back #{note}", "fit" => "exact", "region" => region, "usage_note_native_lang" => note } })
  end

  def add_card(search, **attrs)
    post "/api/v1/flashcards", params: { captured_term_id: search["captured_term"]["id"], response_id: search["response_id"],
                                         card_type: "definition", front: "f", back: "banco", **attrs }, headers: headers
    expect(response).to have_http_status(:ok)
    Flashcard.find(json["flashcard"]["id"])
  end

  # la misma entrada, dos oraciones: la segunda reusa la acepción de la primera
  def two_searches(user: michael)
    first = search(user: user, sentence: "Uno banco.")
    pick_first
    second = search(user: user, sentence: "Dos banco.")
    expect(second["captured_term"]["id"]).to eq(first["captured_term"]["id"])
    [ first, second ]
  end

  def reject(search, user: michael)
    post "/api/v1/captured_terms/#{search['captured_term']['id']}/other_sense", params: { response_id: search["response_id"] }, headers: headers(user)
  end

  describe "la carta" do
    it "sin oración y con dos significados en la entrada, las pistas y «Ver más» son del suyo" do
      ai(meaning("bench", "asiento", "asiento largo"))
      search
      stub_const("AiDictionary::PROMPT_FINGERPRINT", "nuevo") # otro prompt (o modelo): se pregunta otra vez
      ai(meaning("bank", "empresa", "empresa de dinero"))
      bank = search
      expect(CapturedTerm.sole.ai_responses.size).to eq(2)

      card = add_card(bank)
      expect(CardHints.for(card).map { |hint| hint["text"] }.first(2)).to eq([ "empresa de dinero", "bank" ])
      get "/api/v1/flashcards/#{card.id}/source", headers: headers
      expect(json["response"]["short_gloss"]["translation"]).to eq("bank")
    end

    it "en «¿Cómo digo?», la región y la nota son de la opción de su búsqueda" do
      ai(options([ "presentar", "", "note 1" ]))
      search("file a claim", sentence: "One.", mode_hint: "expression")
      ai(options([ "presentar", "México", "note 2" ]))
      second = search("file a claim", sentence: "Two.", mode_hint: "expression")

      card = add_card(second, card_type: "term_translation", front: "file a claim", back: "presentar", extra: { option: "presentar" })
      expect(card.region).to eq("México")
      expect(CardHints.for(card).map { |hint| hint["text"] }).to eq([ "note 2", "back note 2" ])
    end

    it "si no se sabe de cuál salió: lo de su acepción, y sin acepción, nada" do
      ai(meaning("bench", "asiento", "asiento largo"))
      search
      loose = michael.active_language.flashcards.create!(captured_term: CapturedTerm.last, card_type: :definition, front: "f", back: "banco")
      expect([ loose.answer, loose.region, CardHints.for(loose) ]).to eq([ nil, nil, [] ])
      login
      get "/estudiar"
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("source_#{loose.id}")

      search(sentence: "Me senté en el banco.")
      sensed = michael.active_language.flashcards.create!(captured_term: CapturedTerm.last, card_type: :definition, front: "f", back: "banco")
      expect(CardHints.for(sensed).map { |hint| hint["text"] }.first(2)).to eq([ "asiento largo", "bench" ])
    end
  end

  describe "el reporte" do
    it "guarda la búsqueda que se veía y su oración, desde la extensión" do
      first, second = two_searches
      { first => "Uno banco.", second => "Dos banco." }.each do |seen, sentence|
        post "/api/v1/reports", params: { captured_term_id: seen["captured_term"]["id"], response_id: seen["response_id"] }, headers: headers
        expect(Report.last.ai_response_id).to eq(seen["response_id"])
        expect(Report.last.snapshot["context"]).to eq(sentence)
      end
      # una extensión vieja no la manda: la última
      post "/api/v1/reports", params: { captured_term_id: first["captured_term"]["id"] }, headers: headers
      expect(Report.last.ai_response_id).to eq(second["response_id"])
    end

    it "también desde la página de la palabra y desde una carta" do
      first, second = two_searches
      card = add_card(first)
      login
      { term_path(first["captured_term"]["id"]) => first,
        term_path(first["captured_term"]["id"], buscado: "banco", respuesta: second["response_id"]) => second }.each do |path, seen|
        get path
        fields = Nokogiri::HTML(response.body).css("#report input[type=hidden]").to_h { |input| [ input["name"], input["value"] ] }
        post "/reportes", params: fields.slice("term_id", "response_id")
        expect(Report.last.ai_response_id).to eq(seen["response_id"])
      end
      post "/reportes", params: { card_id: card.id }
      expect(Report.last.ai_response_id).to eq(first["response_id"])
      expect(Report.last.snapshot["card_context"]).to eq("Uno banco.")
    end
  end

  describe "rechazar un sentido" do
    # Jake reusa la acepción de Michael, hace una carta y después dice "¿No es este sentido?"
    let!(:mine) { search(sentence: "Fui al banco.") }
    let(:theirs) { search(user: jake, sentence: "Fui al banco.") }

    def card_of(search, user)
      user.active_language.flashcards.create!(captured_term_id: search["captured_term"]["id"], source_response: AiResponse.find(search["response_id"]),
                                              card_type: :definition, front: "f", back: "banco")
    end

    it "sin carta, la búsqueda se borra como siempre" do
      reject(theirs, user: jake)
      expect(AiResponse.exists?(theirs["response_id"])).to be(false)
    end

    it "con carta, la carta conserva sus pistas y su fuente, y para todo lo demás esa búsqueda no existe" do
      card = card_of(theirs, jake)
      hints = CardHints.for(card)
      expect(hints).to be_present
      reject(theirs, user: jake)
      expect(response).to have_http_status(:ok)
      fresh = json

      rejected = AiResponse.find(theirs["response_id"])
      expect(rejected.rejected_at).to be_present
      expect(CardHints.for(Flashcard.find(card.id))).to eq(hints)

      term = rejected.captured_term
      expect(term.searches).to eq([])
      expect(term.search_response(rejected.id)).to be_nil
      expect(SenseExample.where(ai_response_id: rejected.id)).to be_empty
      expect(TermSummary.for(term, jake.active_language)).to include("times_seen" => 1, "short_gloss" => be_present)
      login(jake)
      get term_path(term)
      expect(response).to have_http_status(:ok)
      # no se puede rechazar otra vez
      expect { reject(theirs, user: jake) }.not_to change(AiResponse, :count)
      expect(response).to have_http_status(:unprocessable_content)

      # ni se recicla: ni para quien la rechazó ni para otra persona
      [ jake, learner ].each { |user| expect(search(user: user, sentence: "Fui al banco.")["response_id"]).not_to eq(rejected.id) }
      expect(AiResponse.where("meta->>'recycled_from' = ?", rejected.id.to_s)).to be_empty
      expect(fresh["captured_term"]["id"]).not_to eq(term.id)
    end

    it "rechaza la que se ve, no la última" do
      pick_first
      other = search(user: jake, sentence: "Otro banco.")
      reject(theirs, user: jake)
      expect(AiResponse.where(id: [ theirs["response_id"], other["response_id"] ]).ids).to eq([ other["response_id"] ])
    end
  end

  it "«Abrir en Coco» desde la extensión (?respuesta=) enseña esa búsqueda con su oración" do
    first, second = two_searches
    login
    # la otra oración también sale, pero abajo, entre los ejemplos
    shown = -> { Nokogiri::HTML(response.body).at_css(".aidict-your-sentence").text }
    get term_path(first["captured_term"]["id"], respuesta: second["response_id"])
    expect(shown.call).to include("Dos banco.")
    get term_path(first["captured_term"]["id"])
    expect(shown.call).to include("Uno banco.")
  end

  describe "una pantalla que quedó vieja" do
    it "con la búsqueda rechazada en otra pestaña, no ofrece ni crea la carta con la oración de otra" do
      first, second = two_searches
      reject(second)
      get "/api/v1/captured_terms/#{first['captured_term']['id']}/flashcard_candidates", params: { response_id: second["response_id"] }, headers: headers
      expect(response).to have_http_status(:not_found)
      expect(add_card(second)).to have_attributes(context: nil, ai_response_id: nil)

      login
      term = first["captured_term"]["id"]
      get "/terminos/#{term}/carta", params: { respuesta: second["response_id"] }
      expect(response).to redirect_to(term_path(term))
      get term_path(term, buscado: "banco", respuesta: second["response_id"])
      expect(response).to redirect_to(term_path(term))
    end

    it "si una fusión juntó su entrada con otra, todo sigue funcionando con el id viejo, en cadena también" do
      user_language = michael.active_language
      data = AiDictionary.test_data("banco")
      senses = Array.new(3) { create(:sense, text: "banco", native: en, data: Sense.target_part(data), translation: Sense.native_part(data)) }
      oldest, middle, newest = senses.each_with_index.map do |sense, i|
        user_language.captured_terms.create!(term: "banco", sense: sense, created_at: (3 - i).days.ago).tap do |term|
          term.ai_responses.create!(response_json: data, meta: { "sense_id" => sense.id, "context_sentence" => "Oración #{i}." })
        end
      end
      seen = newest.ai_responses.sole
      senses[2].merge_into!(senses[1])
      senses[1].merge_into!(senses[0])
      expect(CapturedTerm.where(id: [ middle.id, newest.id ])).to be_empty

      put "/api/v1/captured_terms/#{newest.id}/add_to_list", headers: headers
      expect(oldest.reload).to be_state_on_list
      put "/api/v1/captured_terms/#{newest.id}/note", params: { note: "mi nota" }, headers: headers
      expect(oldest.reload.note).to eq("mi nota")
      get "/api/v1/captured_terms/#{newest.id}/flashcard_candidates", params: { response_id: seen.id }, headers: headers
      expect(json["candidates"].first["response_id"]).to eq(seen.id)
      expect(add_card({ "captured_term" => { "id" => newest.id }, "response_id" => seen.id }))
        .to have_attributes(captured_term_id: oldest.id, ai_response_id: seen.id, context: "Oración 2.")
      post "/api/v1/reports", params: { captured_term_id: newest.id, response_id: seen.id }, headers: headers
      expect(Report.last).to have_attributes(captured_term_id: oldest.id, ai_response_id: seen.id)
      login
      get term_path(newest.id, buscado: "banco", respuesta: seen.id)
      expect(response.body).to include("Oración 2.")

      # la entrada de otra persona sigue siendo ajena
      put "/api/v1/captured_terms/#{newest.id}/add_to_list", headers: headers(jake)
      expect(response).to have_http_status(:not_found)
    end
  end
end
