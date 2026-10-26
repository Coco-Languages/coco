require "rails_helper"

# El recorrido de la app web: entrar → buscar → lista → carta → estudiar.
RSpec.describe "App web", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:language_role, :student, user: user, fluency_level: 4) }

  before do
    user.language_roles.create!(is_native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  it "sin sesión manda a entrar" do
    delete "/salir"
    get "/"
    expect(response).to redirect_to("/entrar")
  end

  it "rechaza una contraseña incorrecta" do
    delete "/salir"
    post "/entrar", params: { email: "michael@example.com", password: "nop" }
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "busca, agrega a la lista, saca una carta y la estudia" do
    get "/?word=llevar&go=1"
    expect(response.body).to include('value="llevar"')

    post "/buscar", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
    term = CapturedTerm.last
    expect(response).to redirect_to(term_path(term, buscado: "llevar"))
    follow_redirect!
    expect(response.body).to include("test gloss for llevar", "significado de prueba", "Hueco en tu mapa")

    patch "/terminos/#{term.id}/lista"
    expect(term.reload).to be_state_on_list
    get "/lista"
    expect(response.body).to include("llevar", "Lo más importante ahora")

    get "/terminos/#{term.id}/carta"
    expect(response.body).to include("Definición", "Traducción", "Frase")

    post "/terminos/#{term.id}/carta",
         params: { card_type: "definition", front: "(sentido de prueba)", back: "llevar", extra: { hint: "carry" } }
    expect(term.reload).to be_state_learned
    card = Flashcard.last
    expect(card.extra).to eq("hint" => "carry")

    get "/estudiar"
    expect(response.body).to include("(sentido de prueba)", "Llevo dos horas esperando.", "Mal", "Bien")

    patch "/estudiar/#{card.id}", params: { quality: "good" }
    expect(card.reload.step).to eq(0)
    expect(response).to redirect_to("/estudiar")

    get "/cartas/#{card.id}/fuente"
    expect(response.body).to include("significado de prueba")
  end

  it "una búsqueda fallida vuelve al formulario con lo escrito" do
    allow(AiDictionary).to receive(:lookup).and_raise(AiDictionary::Error, "boom")
    post "/buscar", params: { word: "llevar", context: "", mode: "meaning" }
    expect(response).to redirect_to(root_path(word: "llevar", context: "", mode: "meaning"))
  end

  it "fijar el nivel recalcula el veredicto" do
    patch "/nivel", params: { fluency_level: 2, back: "/lista" }
    expect(role.reload.fluency_level).to eq(2)
    expect(response).to redirect_to("/lista")
  end

  it "editar una carta no toca su calendario" do
    card = role.flashcards.create!(card_type: :definition, front: "a", back: "b")
    expect { patch "/cartas/#{card.id}", params: { front: "nuevo", back: "b" } }
      .not_to(change { card.reload.next_action_date })
    expect(card.front).to eq("nuevo")
  end
end
