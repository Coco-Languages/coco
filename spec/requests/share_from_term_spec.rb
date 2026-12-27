require "rails_helper"

# El ícono de compartir de una definición tuya (terms#share).
RSpec.describe "Compartir desde una entrada", type: :request do
  let!(:spanish) { create(:language, :español) }
  let!(:english) { create(:language, :inglés) }
  let!(:user) { create(:user, name: "Michael King", email: "michael@example.com", password: "secreto123") }

  def login
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  before do
    user.user_languages.create!(native: true, language: english)
    user.user_languages.create!(active: true, language: spanish, fluency_level: 4)
  end

  def search
    post "/buscar", params: { word: "chamba", context: "No tengo chamba", mode: "meaning" }
    CapturedTerm.last
  end

  it "la página de la palabra lleva el ícono, y abre la vista previa del link en tu par de idiomas" do
    login
    term = search
    search_record = term.searches.last
    get "/terminos/#{term.id}"
    expect(response.body).to include("aidict-share-icon", "/terminos/#{term.id}/compartir")

    get "/terminos/#{term.id}/compartir", params: { respuesta: search_record.id }
    shared = SharedDefinition.last
    expect(response).to redirect_to("/d/#{shared.token}?nuevo=1")
    expect(shared).to have_attributes(user: user, captured_term: term, ai_response: search_record, language: spanish,
                                      native_language: english, word: "chamba", context: "No tengo chamba")
    follow_redirect!
    expect(response.body).to include("aidict-share-bar", "No tengo chamba", "/terminos/#{term.id}", "/compartir?context=No+tengo+chamba")

    expect { get "/terminos/#{term.id}/compartir", params: { respuesta: search_record.id } }.not_to change(SharedDefinition, :count)
  end

  it "desde la extensión sin sesión en la web: entras y sigues hasta la vista previa" do
    login
    term = search
    delete "/salir"
    get "/terminos/#{term.id}/compartir"
    login
    expect(response).to redirect_to("/terminos/#{term.id}/compartir")
  end

  it "no comparte la entrada de otra persona" do
    login
    term = search
    term.update!(user: create(:user))
    get "/terminos/#{term.id}/compartir"
    expect(response).to have_http_status(:not_found)
    expect(SharedDefinition.count).to eq(0)
  end
end
