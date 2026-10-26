require "rails_helper"

# La búsqueda en dos tiempos: primero la cabeza (gloss, banda), luego un "visit" a la página con el matiz.
RSpec.describe "Búsqueda en dos tiempos", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user, fluency_level: 4) }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  it "manda la cabeza y luego el visit a la página del término" do
    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    term = CapturedTerm.last
    head, visit = response.body.split("</turbo-stream>").first(2)
    expect(head).to include('action="update"', 'target="search-answer"', "test gloss for llevar", "Gap in your map")
    expect(head).not_to include("significado de prueba") # el matiz no va en la cabeza
    expect(visit).to include('action="visit"', "url=\"#{term_path(term, buscado: 'llevar')}\"")
  end

  it "con la búsqueda vacía avisa sin buscar" do
    post "/buscar/vivo", params: { word: " " }
    expect(response.body).to include("search-answer")
    expect(CapturedTerm.count).to eq(0)
  end

  it "si la IA falla, lo dice en la página" do
    allow(AiDictionary).to receive(:lookup).and_raise(AiDictionary::Error, "boom")
    post "/buscar/vivo", params: { word: "llevar" }
    expect(response.body).to include("search-answer", "The search failed")
  end
end
