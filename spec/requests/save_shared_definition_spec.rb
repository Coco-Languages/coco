require "rails_helper"

# Guardar en tus cartas una definición que te compartieron (shared_definitions#save).
RSpec.describe "Guardar una definición compartida", type: :request do
  let!(:spanish) { create(:language, :español) }
  let!(:english) { create(:language, :inglés) }
  let!(:sharer) { learner("michael@example.com") }

  def learner(email, native: english, studies: spanish)
    create(:user, email: email, password: "secreto123").tap do |user|
      user.user_languages.create!(native: true, language: native)
      user.user_languages.create!(active: true, language: studies, fluency_level: 4)
    end
  end

  def login(user)
    post "/entrar", params: { email: user.email, password: "secreto123" }
  end

  let!(:shared) do
    login(sharer)
    post "/buscar", params: { word: "chamba", context: "No tengo chamba", mode: "meaning" }
    term = CapturedTerm.last
    SharedDefinition.from_entry!(term: term, response: term.searches.last)
  end

  it "con el mismo par de idiomas: tu entrada y tu respuesta, sin IA, y al selector de cartas" do
    friend = learner("paco@example.com")
    login(friend)
    get "/d/#{shared.token}"
    expect(response.body).to include("/d/#{shared.token}/guardar")

    expect(AiDictionary).not_to receive(:lookup)
    expect(SensePicker).not_to receive(:pick_sense)
    post "/d/#{shared.token}/guardar"

    term = friend.captured_terms.sole
    mine = term.searches.sole
    expect(response).to redirect_to("/terminos/#{term.id}/carta?respuesta=#{mine.id}")
    expect(term).to have_attributes(language: spanish, context: "No tengo chamba", sense: shared.sense)
    expect(mine).to have_attributes(user: friend, source: "recycled", native_language: english)
    expect(mine.meta["shared_definition_id"]).to eq(shared.id)
    follow_redirect!
    expect(response.body).to include("chamba")

    expect { post "/d/#{shared.token}/guardar" }.not_to change { [ CapturedTerm.count, AiResponse.count ] }
  end

  it "funciona aunque quien compartió ya haya borrado su entrada" do
    sharer.captured_terms.destroy_all
    friend = learner("paco@example.com")
    login(friend)
    post "/d/#{shared.token}/guardar"
    expect(friend.captured_terms.sole.searches.sole.answer["meaning"]).to be_present
  end

  it "sin botón ni guardado para otro nativo, quien no estudia ese idioma o quien la compartió" do
    french = create(:language, name: "french", code: "fr")
    others = [ learner("claire@example.com", native: french), learner("sam@example.com", studies: french), sharer ]
    others.each do |user|
      login(user)
      get "/d/#{shared.token}"
      expect(response.body).not_to include("/guardar")
      expect { post "/d/#{shared.token}/guardar" }.not_to change(CapturedTerm, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  it "sin botón ni guardado si no hay de qué hacer carta" do
    friend = learner("paco@example.com")
    login(friend)
    %w[other_language unrecognizable].each do |kind|
      shared.update!(response_json: shared.response_json.merge("detected_case" => kind))
      get "/d/#{shared.token}"
      expect(response.body).not_to include("/guardar")
      expect { post "/d/#{shared.token}/guardar" }.not_to change { [ CapturedTerm.count, AiResponse.count ] }
      expect(response).to have_http_status(:not_found)
    end
  end

  it "sin sesión no hay botón y el POST manda a entrar" do
    delete "/salir"
    get "/d/#{shared.token}"
    expect(response.body).not_to include("/guardar")
    post "/d/#{shared.token}/guardar"
    expect(response).to redirect_to("/entrar")
  end
end
