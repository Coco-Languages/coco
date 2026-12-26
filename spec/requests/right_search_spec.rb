require "rails_helper"

# Qué búsqueda anterior de la misma oración se reusa, y qué se conserva al rechazar o fusionar
# (coco-hq, git show 203aa58:docs/auditoria-diccionario.md, C1, C2, D1 y E3).
RSpec.describe "La búsqueda que toca", type: :request do
  let!(:es) { create(:language, :español) }
  let!(:en) { create(:language, :inglés) }
  let!(:fr) { create(:language, :francés) }
  let(:michael) { learner(en) }
  let(:anne) { learner(en) }
  let(:luc) { learner(fr) }
  let(:sentence) { "Fui al banco a sacar dinero." }

  def learner(native)
    create(:user).tap do |user|
      user.user_languages.create!(native: true, language: native)
      user.user_languages.create!(active: true, native: false, language: es)
    end
  end

  def headers(user) = { "Authorization" => "Bearer #{ApiToken.issue(user)}" }
  def json = JSON.parse(response.body)

  def search(user, context: sentence)
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: "banco", context_sentence: context }, headers: headers(user)
    expect(response).to have_http_status(:ok)
    json
  end

  def reject(user, search)
    post "/api/v1/captured_terms/#{search['captured_term']['id']}/other_sense", params: { response_id: search["response_id"] }, headers: headers(user)
    json
  end

  def picks(&choice)
    allow(SensePicker).to receive(:pick_sense) do |candidates:, **|
      sense = choice.call(candidates)
      [ sense, { "picker_choice" => sense ? candidates.index(sense) + 1 : 0, "picker_candidates" => candidates.map(&:id) }, nil ]
    end
  end

  # lo que la llamada completa dice de esta oración, en los dos idiomas
  def with_note
    answer = AiDictionary.test_data("banco").merge("form_translation" => "to the bank")
    answer["meaning"]["target_language_version"]["contextual_meaning"] = "nota"
    answer["meaning"]["native_language_version"]["contextual_meaning"] = "note"
    allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(answer, {}))
  end

  def notes(search)
    [ "target_language_version", "native_language_version" ].map { |version| search["response"]["meaning"][version]["contextual_meaning"] } << search["response"]["form_translation"]
  end

  describe "la nota de tu oración" do
    it "no se pierde porque alguien con otro idioma la buscó después: ni la tuya ni la de un tercero con tu idioma" do
      with_note
      expect(notes(search(michael))).to eq([ "nota", "note", "to the bank" ])
      expect(notes(search(luc)).first(2)).to eq([ "nota", nil ]) # en francés, nadie la escribió
      expect(notes(search(michael))).to eq([ "nota", "note", "to the bank" ])
      expect(notes(search(anne))).to eq([ "nota", "note", "to the bank" ])
      expect(AiResponse.where(user: anne).sole.response_json["form_translation"]).to eq("to the bank") # y así queda guardada
      expect(notes(search(learner(fr))).first(2)).to eq([ "nota", nil ])
      expect(Sense.count).to eq(1)
    end
  end

  describe "cuando no hay acuerdo sobre la oración" do
    # Anne dice que en esta oración no es la acepción de Michael, y nace otra
    def disagree
      mine = search(michael)
      picks { nil }
      theirs = reject(anne, search(anne))
      expect(theirs["sense"]["id"]).not_to eq(mine["sense"]["id"])
      [ mine, theirs ]
    end

    it "la palabra de cada quien sigue donde estaba" do
      mine, theirs = disagree
      expect(SensePicker).not_to receive(:pick_sense)
      expect(search(michael)["response_id"]).to eq(mine["response_id"])
      expect(search(anne)["response_id"]).to eq(theirs["response_id"])
      expect([ michael, anne ].map { |user| user.captured_terms.count }).to eq([ 1, 1 ])
    end

    it "para quien llega después decide el selector, entre las dos" do
      mine, theirs = disagree
      offered = nil
      picks { |candidates| (offered = candidates).find { |sense| sense.id == mine["sense"]["id"] } }
      expect(AiDictionary).not_to receive(:lookup)
      expect(search(luc)["sense"]["id"]).to eq(mine["sense"]["id"])
      expect(offered.map(&:id)).to contain_exactly(mine["sense"]["id"], theirs["sense"]["id"])
    end

    it "también si la única búsqueda que queda es la del rechazo" do
      stored = search(michael, context: "El banco abre a las nueve.")
      picks(&:first)
      seen = search(anne)
      expect(seen["sense"]["id"]).to eq(stored["sense"]["id"])
      picks { nil }
      reject(anne, seen)
      expect(AiResponse.where("meta->>'context_sentence' = ?", sentence).count).to eq(1)

      picks { |candidates| candidates.find { |sense| sense.id == stored["sense"]["id"] } }
      expect(search(luc)["sense"]["id"]).to eq(stored["sense"]["id"])
    end

    it "si las dos se fusionan, ya no hay nada que decidir" do
      mine, theirs = disagree
      Sense.find(theirs["sense"]["id"]).merge_into!(Sense.find(mine["sense"]["id"]))
      expect(SensePicker).not_to receive(:pick_sense)
      expect(search(luc)["sense"]["id"]).to eq(mine["sense"]["id"])
    end
  end

  describe "lo que escribiste en una entrada que desaparece" do
    let(:saved) { 3.days.ago.change(usec: 0) }

    it "al rechazar: tu nota y el día que la guardaste pasan a la entrada nueva" do
      search(michael)
      wrong = search(anne)
      old = CapturedTerm.find(wrong["captured_term"]["id"])
      old.update!(note: "la de la esquina", state: :on_list, listed_at: saved)
      report = Report.capture!(user: anne, source: "term", term: old)

      fresh = CapturedTerm.find(reject(anne, wrong)["captured_term"]["id"])
      expect(CapturedTerm.exists?(old.id)).to be(false)
      expect(fresh).to have_attributes(note: "la de la esquina", state: "on_list", listed_at: saved)
      expect(report.reload.captured_term).to eq(fresh)
    end

    it "si la entrada sigue por otra búsqueda, conserva lo suyo" do
      search(michael)
      wrong = search(anne)
      picks(&:first)
      search(anne, context: "Otro banco.")
      old = CapturedTerm.find(wrong["captured_term"]["id"])
      old.update!(note: "la de la esquina", state: :on_list, listed_at: saved)
      fresh = CapturedTerm.find(reject(anne, wrong)["captured_term"]["id"])
      expect(old.reload).to have_attributes(note: "la de la esquina", listed_at: saved)
      expect(fresh).to have_attributes(note: nil, state: "on_list")
    end

    it "al fusionar: las dos notas y el primer día, gane la entrada que gane" do
      data = AiDictionary.test_data("banco")
      [ [ 5, 1 ], [ 1, 5 ] ].each do |ages|
        user = learner(en)
        entries = ages.zip([ "nota uno", "nota dos" ], [ saved, 1.day.ago ]).map do |days, note, listed_at|
          sense = create(:sense, text: "banco", native: en, data: Sense.target_part(data), translation: Sense.native_part(data))
          user.active_language.captured_terms.create!(term: "banco", sense: sense, note: note, state: :on_list, listed_at: listed_at, created_at: days.days.ago)
        end
        entries[1].sense.merge_into!(entries[0].sense)
        kept = user.captured_terms.sole
        expect(kept.listed_at).to eq(saved)
        expect(kept.note.split("\n\n")).to contain_exactly("nota uno", "nota dos")
      end
    end
  end

  describe "rechazar mientras contesta la IA" do
    it "la llamada va fuera de la transacción, y un segundo toque no crea nada" do
      search(michael)
      wrong = search(anne)
      transactions = AiResponse.connection.open_transactions
      calls = 0
      allow(AiDictionary).to receive(:lookup) do
        calls += 1
        expect(AiResponse.connection.open_transactions).to eq(transactions)
        second = SenseRejection.call(term: CapturedTerm.find(wrong["captured_term"]["id"]), user_language: anne.active_language,
                                     native_language: en, response_id: wrong["response_id"])
        expect(second).to be_nil
        AiDictionary::Result.new(AiDictionary.test_data("banco"), {})
      end
      reject(anne, wrong)
      expect(response).to have_http_status(:ok)
      expect([ calls, Sense.count, anne.captured_terms.count, AiResponse.where(user: anne).count ]).to eq([ 1, 2, 1, 1 ])
    end

    # lo mismo que deja un kill: ni ensure ni rescue alcanzan a correr
    def cut_short(wrong, at:)
      AiResponse.where(id: wrong["response_id"]).update_all(rejection_started_at: at)
    end

    it "si el servidor se reinicia en medio, la búsqueda no se esconde y se puede rechazar otra vez" do
      search(michael)
      wrong = search(anne)
      cut_short(wrong, at: 10.seconds.ago)
      expect(CapturedTerm.find(wrong["captured_term"]["id"]).searches.map(&:id)).to eq([ wrong["response_id"] ])
      expect(AiDictionary).not_to receive(:lookup)
      reject(anne, wrong) # la otra puede seguir en curso
      expect(response).to have_http_status(:unprocessable_content)
      RSpec::Mocks.space.proxy_for(AiDictionary).reset

      travel(SenseRejection::CLAIM + 1.second) { reject(anne, wrong) }
      expect(response).to have_http_status(:ok)
      expect(AiResponse.exists?(wrong["response_id"])).to be(false)
      expect(anne.captured_terms.count).to eq(1)
    end

    it "si la limpieza falla a la mitad, te toca la respuesta nueva y la de antes queda entera, para rechazarla otra vez" do
      search(michael)
      wrong = search(anne)
      old = CapturedTerm.find(wrong["captured_term"]["id"])
      old.update!(note: "la de la esquina")
      allow_any_instance_of(CapturedTerm).to receive(:keep_from!).and_raise(ActiveRecord::StatementInvalid, "se cortó")
      fresh = reject(anne, wrong)
      expect(response).to have_http_status(:ok)
      expect(fresh["captured_term"]["id"]).not_to eq(old.id)
      expect(old.reload).to have_attributes(note: "la de la esquina")
      expect(old.searches.sole).to have_attributes(id: wrong["response_id"], rejected_at: nil, rejection_started_at: nil)
      expect(SenseExample.where(ai_response_id: wrong["response_id"])).to be_present

      allow_any_instance_of(CapturedTerm).to receive(:keep_from!).and_call_original
      reject(anne, wrong)
      expect(response).to have_http_status(:ok)
      expect(AiResponse.exists?(wrong["response_id"])).to be(false)
      expect(anne.captured_terms.where("note LIKE '%esquina%'").count).to eq(1)
    end

    it "una carta que haces en ese rato conserva su búsqueda" do
      search(michael)
      wrong = search(anne)
      card = nil
      allow(AiDictionary).to receive(:lookup) do
        card = anne.active_language.flashcards.create!(captured_term_id: wrong["captured_term"]["id"], ai_response_id: wrong["response_id"],
                                                       card_type: :definition, front: "f", back: "banco")
        AiDictionary::Result.new(AiDictionary.test_data("banco"), {})
      end
      reject(anne, wrong)
      expect(card.reload.ai_response_id).to eq(wrong["response_id"])
      expect(card.captured_term_id).to eq(wrong["captured_term"]["id"])
    end

    it "si algo falla, la búsqueda vuelve a contar" do
      search(michael)
      wrong = search(anne)
      allow(AiDictionary).to receive(:lookup).and_raise(AiDictionary::Error, "caída")
      reject(anne, wrong)
      expect(response).to have_http_status(:bad_gateway)
      expect(AiResponse.searches.find(wrong["response_id"]).captured_term_id).to eq(wrong["captured_term"]["id"])
      expect(SenseExample.where(ai_response_id: wrong["response_id"])).to be_present
    end
  end
end
