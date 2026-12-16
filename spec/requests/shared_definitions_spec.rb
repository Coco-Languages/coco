require "rails_helper"

# Compartir una definición: buscar con otro par de idiomas (para un amigo), el link público /d/:token
# y el registro con ese link como invitación.
RSpec.describe "Definiciones compartidas", type: :request do
  let!(:spanish) { create(:language, :español) }
  let!(:english) { create(:language, :inglés) }
  let!(:user) { create(:user, name: "Michael King", email: "michael@example.com", password: "secreto123") }

  before do
    user.user_languages.create!(native: true, language: english)
    user.user_languages.create!(active: true, language: spanish, fluency_level: 4)
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  it "busca una palabra en inglés explicada en español y abre su página para compartir" do
    expect(AiDictionary).to receive(:lookup)
      .with(hash_including(word_or_phrase: "grass-fed", target_language: "Inglés", native_language: "Español"))
      .and_call_original

    post "/buscar/para-otro", params: { word: "grass-fed", context: "We only buy grass-fed beef", language: "en", native: "es" }

    shared = SharedDefinition.last
    expect(response).to redirect_to("/d/#{shared.token}?nuevo=1")
    expect(shared).to have_attributes(user: user, language: english, native_language: spanish, word: "grass-fed",
                                      context: "We only buy grass-fed beef")
    expect(shared.summary["short_gloss"]).to be_present
    expect(shared.summary).not_to have_key("recommendation")
    # la entrada queda en tu cuenta, en el idioma de la palabra, sin ir a tu lista
    expect(shared.captured_term).to have_attributes(user_id: user.id, language_id: english.id, state: "captured")
    expect(user.user_languages.count).to eq(2) # no te suma "inglés" a tus idiomas (ya es tu nativo)

    follow_redirect!
    expect(response.body).to include("aidict-share-bar", "grass-fed", "We only buy grass-fed beef")
    expect(shared.reload.views_count).to eq(0) # tú no cuentas como visita
  end

  it "funciona con un idioma que no es tuyo, sin sumarlo a tus idiomas" do
    french = create(:language, :francés)
    post "/buscar/para-otro", params: { word: "banco", language: "es", native: "fr" }
    expect(SharedDefinition.last).to have_attributes(language: spanish, native_language: french)

    post "/buscar/para-otro", params: { word: "chouette", language: "fr", native: "es" }
    expect(SharedDefinition.last.captured_term.language).to eq(french)
    expect(user.user_languages.count).to eq(2)
  end

  it "rechaza el mismo idioma dos veces o uno que no se ofrece" do
    post "/buscar/para-otro", params: { word: "hola", language: "es", native: "es" }
    expect(response).to redirect_to(root_path(word: "hola"))
    post "/buscar/para-otro", params: { word: "hola", language: "xx", native: "es" }
    expect(SharedDefinition.count).to eq(0)
  end

  it "comparte lo que ves en tu página del término, y dos veces lo mismo da el mismo link" do
    post "/buscar", params: { word: "banco", context: "Me senté en el banco" }
    term = CapturedTerm.last

    post "/compartir", params: { term_id: term.id, buscado: "banco" }
    shared = SharedDefinition.last
    expect(shared).to have_attributes(captured_term: term, language: spanish, native_language: english,
                                      context: "Me senté en el banco", word: "banco")

    post "/compartir", params: { term_id: term.id, buscado: "banco" }
    expect(SharedDefinition.count).to eq(1)
  end

  describe "la página pública" do
    let(:shared) do
      post "/buscar/para-otro", params: { word: "grass-fed", context: "grass-fed beef", language: "en", native: "es" }
      delete "/salir"
      SharedDefinition.last
    end

    it "se ve sin cuenta, en el idioma de quien la recibe, con vista previa e invitación" do
      get "/d/#{shared.token}"

      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include('<html lang="es">', "Michael te compartió esto", 'property="og:title" content="grass-fed"',
                              'name="robots" content="noindex, nofollow"', "/registro?d=#{shared.token}",
                              'data-speak-lang-value="en"') # la voz, en el idioma de la palabra
      expect(body).not_to include("aidict-share-bar", "aidict-level-picker")
      expect(shared.reload.views_count).to eq(1)
    end

    it "las vistas previas de WhatsApp no cuentan como visita" do
      get "/d/#{shared.token}", headers: { "User-Agent" => "WhatsApp/2.23.20.0" }
      expect(shared.reload.views_count).to eq(0)
    end

    it "un token que no existe es 404" do
      get "/d/nada"
      expect(response).to have_http_status(:not_found)
    end

    it "el link sirve de invitación: registro sin código, con los idiomas ya elegidos" do
      ENV["INVITE_CODE"], previous = "", ENV["INVITE_CODE"]
      get "/registro", params: { d: shared.token }
      expect(response.body).not_to include("invite_code")
      expect(response.body).to include('<option selected="selected" value="es">')

      post "/registro", params: { d: shared.token, name: "Amigo", email: "amigo@example.com", password: "secreto123",
                                  native: "es", learning: "en" }
      expect(response).to redirect_to("/")
      expect(User.find_by(email: "amigo@example.com").active_language.language).to eq(english)
    ensure
      ENV["INVITE_CODE"] = previous
    end
  end
end

RSpec.describe "API: compartir una entrada", type: :request do
  let!(:spanish) { create(:language, :español) }
  let!(:english) { create(:language, :inglés) }
  let!(:user) { create(:user) }

  before do
    user.user_languages.create!(native: true, language: english)
    user.user_languages.create!(active: true, language: spanish)
  end

  it "devuelve el link público de la última respuesta de la entrada" do
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: "banco", context_sentence: "Me senté en el banco" }, headers: valid_headers
    term_id = json[:captured_term][:id]

    post "/api/v1/captured_terms/#{term_id}/share", headers: valid_headers
    shared = SharedDefinition.last
    expect(json[:url]).to eq("http://www.example.com/d/#{shared.token}")
    expect(shared).to have_attributes(word: "banco", context: "Me senté en el banco", native_language: english)
  end

  it "404 con una entrada que no es tuya" do
    post "/api/v1/captured_terms/0/share", headers: valid_headers
    expect(response).to have_http_status(:not_found)
  end
end
