require "rails_helper"

# El recorrido de la app web: entrar → buscar → lista → carta → estudiar.
RSpec.describe "App web", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user, fluency_level: 4) }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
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
    expect(response.body).to include("test gloss for llevar", "significado de prueba", "Gap in your map")

    patch "/terminos/#{term.id}/lista"
    expect(term.reload).to be_state_on_list
    get "/lista"
    expect(response.body).to include("llevar", "Most important now")

    get "/terminos/#{term.id}/carta"
    expect(response.body).to include("Definition", "Translation", "Phrase")

    post "/terminos/#{term.id}/carta",
         params: { card_type: "definition", front: "(sentido de prueba)", back: "llevar", extra: { hint: "carry" } }
    expect(term.reload).to be_state_learned
    card = Flashcard.last
    expect(card.extra).to eq("hint" => "carry")

    get "/estudiar"
    expect(response.body).to include("(sentido de prueba)", "Llevo dos horas esperando.", "Wrong", "Good")

    patch "/estudiar/#{card.id}", params: { quality: "good" }
    expect(card.reload.step).to eq(0)
    expect(response).to redirect_to("/estudiar")

    get "/cartas/#{card.id}/fuente"
    expect(response.body).to include("significado de prueba")
  end

  it "la fuente de la carta muestra las etiquetas de uso" do
    data = AiDictionary.test_data("pedo").merge("register" => %w[vulgar slang], "region" => "México", "understood_by" => "many")
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/buscar", params: { word: "pedo", context: "Estaba bien pedo.", mode: "meaning" }
    term = CapturedTerm.last
    post "/terminos/#{term.id}/carta", params: { card_type: "definition", front: "pedo", back: "drunk" }

    get "/cartas/#{Flashcard.last.id}/fuente"
    expect(response.body).to include("⚠ Vulgar", "Slang", "México", "outside México, not everyone understands it", "significado de prueba")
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

  describe "idioma de la interfaz" do
    it "sigue el idioma nativo (inglés aquí)" do
      get "/lista"
      expect(response.body).to include('lang="en"', "Captured terms", "My level in", "A few words show up far more")
    end

    it "un nativo de español la ve en español" do
      user.user_languages.find_by(native: true).update!(language: create(:language, :español))
      get "/lista"
      expect(response.body).to include('lang="es"', "Términos capturados", "Mi nivel en")
    end

    it "un nativo de francés la ve en francés" do
      user.user_languages.find_by(native: true).update!(language: create(:language, :francés))
      get "/lista"
      expect(response.body).to include('lang="fr"', "Termes capturés", "Mon niveau en")
    end

    it "?locale= la cambia y se queda en una cookie" do
      get "/lista", params: { locale: "es" }
      expect(response.body).to include("Términos capturados")
      get "/estudiar"
      expect(response.body).to include("Terminaste por hoy")
    end

    it "sin sesión usa el idioma del navegador" do
      delete "/salir"
      get "/entrar", headers: { "Accept-Language" => "en-US,en;q=0.9" }
      expect(response.body).to include("Log in")
      get "/entrar", headers: { "Accept-Language" => "es-MX,es;q=0.9" }
      expect(response.body).to include("Entrar")
    end
  end

  it "editar una carta no toca su calendario" do
    card = role.flashcards.create!(card_type: :definition, front: "a", back: "b")
    expect { patch "/cartas/#{card.id}", params: { front: "nuevo", back: "b" } }
      .not_to(change { card.reload.next_action_date })
    expect(card.front).to eq("nuevo")
  end
end
