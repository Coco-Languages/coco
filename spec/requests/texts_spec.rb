require "rails_helper"

# Leer: pegar un texto y tocar sus palabras; las de tu mazo, marcadas sin IA.
RSpec.describe "Leer", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user, fluency_level: 4) }
  let(:language) { role.language }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  it "pega un texto, lo muestra con cada palabra tocable (con su oración) y marca las de tu mazo" do
    lemma = Lemma.for!(language, "correr")
    Inflection.create!(language: language, form: "corriste", lemma: lemma, source: "list")
    term = role.captured_terms.create!(term: "correr", form: "corriste", state: "learned")
    role.flashcards.create!(captured_term: term, card_type: "definition", front: "correr", back: "to run")

    get "/leer"
    expect(response.body).to include("Paste something real")

    post "/leer", params: { text: { body: "¿Corriste ayer? Sí, corrí mucho.\nY hoy descanso." } }
    text = UserText.last
    expect(response).to redirect_to("/leer/#{text.id}")
    expect(text).to have_attributes(user: user, language: language, kind: "read", title: "¿Corriste ayer? Sí, corrí mucho.")

    get "/leer/#{text.id}"
    page = Nokogiri::HTML(response.body)
    words = page.css("a.read-word")
    expect(words.map(&:text)).to eq(%w[Corriste ayer Sí corrí mucho Y hoy descanso])
    # la palabra lleva su oración como contexto, por el camino del Atajo (busca sola)
    href = CGI.unescape(words.first["href"])
    expect(href).to include("word=Corriste", "context=¿Corriste ayer?", "go=1")
    expect(CGI.unescape(words.last["href"])).to include("context=Y hoy descanso.")
    # "Corriste" llega a correr por inflections, y correr está en el mazo; "corrí" no está en la lista
    expect(page.css("a.read-word--deck").map(&:text)).to eq(%w[Corriste])
    expect(page.css(".read-text p").size).to eq(2)
  end

  it "sin texto no guarda y lo dice; solo ves tus textos" do
    post "/leer", params: { text: { body: "  " } }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("Paste a text to read it.")

    other = create(:user, email: "otra@example.com", password: "secreto123")
    theirs = UserText.create!(user: other, language: language, body: "Hola")
    get "/leer/#{theirs.id}"
    expect(response).to have_http_status(:not_found)
  end
end
