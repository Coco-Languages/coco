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

  it "la vista previa no escribe nada; el POST crea el link en tu par de idiomas, y repetirlo da el mismo" do
    login
    term = search
    search_record = term.searches.last
    get "/terminos/#{term.id}"
    expect(response.body).to include("aidict-share-icon", "/terminos/#{term.id}/compartir")

    expect { get "/terminos/#{term.id}/compartir", params: { respuesta: search_record.id } }.not_to change(SharedDefinition, :count)
    expect(response.body).to include("aidict-share-bar", "No tengo chamba", "/terminos/#{term.id}?respuesta=#{search_record.id}",
                                     "/compartir?context=No+tengo+chamba")
    expect(response.body).not_to include("og:url", "/d/")

    post "/terminos/#{term.id}/compartir", params: { respuesta: search_record.id }
    shared = SharedDefinition.last
    expect(response.parsed_body["url"]).to eq("http://www.example.com/d/#{shared.token}")
    expect(shared).to have_attributes(user: user, captured_term: term, ai_response: search_record, language: spanish,
                                      native_language: english, word: "chamba", context: "No tengo chamba")
    expect { post "/terminos/#{term.id}/compartir", params: { respuesta: search_record.id } }.not_to change(SharedDefinition, :count)
  end

  it "volver lleva al mismo encuentro que abriste, aunque el link sea uno reusado del menú" do
    login
    term = search
    first = term.searches.last
    second = first.dup.tap(&:save!) # otro encuentro de la misma entrada
    SharedDefinition.from_entry!(term: term, response: first).update!(captured_term: nil)

    [ first, second ].each do |encounter|
      get "/terminos/#{term.id}/compartir", params: { respuesta: encounter.id }
      expect(response.body).to include("/terminos/#{term.id}?respuesta=#{encounter.id}")
    end
  end

  it "con protección CSRF, el POST sin token no crea nada" do
    login
    term = search
    ActionController::Base.allow_forgery_protection = true
    post "/terminos/#{term.id}/compartir"
    expect(response).to have_http_status(:unprocessable_content)
    expect(SharedDefinition.count).to eq(0)
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  it "lo que decides va arriba y «Compartir» fijo abajo, sin la barra de pestañas" do
    allow_any_instance_of(User).to receive(:admin?).and_return(true)
    login
    term = search
    get "/terminos/#{term.id}/compartir", params: { respuesta: term.searches.last.id }
    page = Nokogiri::HTML(response.body)
    top = page.at_css(".aidict-share-top")
    expect(top.at_css("[data-share-target=invite]")).to be_present
    expect(top.text).to include("Anyone with the link can see")
    bar = page.at_css(".aidict-share-bar--pinned")
    expect(bar.at_css("[data-share-target=button]").text).to eq("Share")
    expect(bar.ancestors(".aidict-page").first["data-controller"]).to eq("share") # la casilla y el botón, un mismo controller
    expect(page.css(".aidict-share-top ~ .aidict-result ~ .aidict-share-bar--pinned")).to be_present
    expect(page.at_css(".tabbar")).to be_nil
  end

  it "cambiar el idioma de la interfaz en la vista previa no cambia qué búsqueda compartes" do
    login
    term = search
    get "/terminos/#{term.id}/compartir", params: { respuesta: term.searches.last.id }
    links = Nokogiri::HTML(response.body).css(".aidict-locale-switch a").map { |a| a["href"] }
    expect(links).to include("/terminos/#{term.id}/compartir?locale=fr&respuesta=#{term.searches.last.id}")
  end

  it "el pie de idiomas no se lleva ?go= (volvería a lanzar la búsqueda)" do
    login
    term = search
    get "/terminos/#{term.id}/compartir", params: { respuesta: term.searches.last.id, go: "1" }
    links = Nokogiri::HTML(response.body).css(".aidict-locale-switch a").map { |a| a["href"] }
    expect(links.size).to eq(2)
    expect(links.grep(/go=/)).to be_empty
  end

  it "solo un admin puede sumar una invitación al link" do
    login
    term = search
    post "/terminos/#{term.id}/compartir", params: { invitar: "1" }
    expect(Invitation.count).to eq(0)
    allow_any_instance_of(User).to receive(:admin?).and_return(true)
    post "/terminos/#{term.id}/compartir", params: { invitar: "1" }
    expect(response.parsed_body["url"]).to end_with("?i=#{Invitation.last.token}")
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
    post "/terminos/#{term.id}/compartir"
    expect(response).to have_http_status(:not_found)
    expect(SharedDefinition.count).to eq(0)
  end
end
