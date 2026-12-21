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

  it "de una búsqueda a Leer sin volver a pegar: tu oración, o lo que buscaste si es largo; el mismo texto se reabre" do
    term = role.captured_terms.create!(term: "llevar")
    term.ai_responses.create!(response_json: {}, meta: { "context_sentence" => "Me llevé el libro a casa." })
    get "/terminos/#{term.id}", params: { buscado: "llevé" }
    form = Nokogiri::HTML(response.body).at_css("form.aidict-read-this-form[action='/leer']")
    expect(form.at_css("button").text).to eq("Read this text")
    expect(form.at_css("input[name='text[body]']")["value"]).to eq("Me llevé el libro a casa.")

    expect { post "/leer", params: { text: { body: "Me llevé el libro a casa." } } }.to change(UserText, :count).by(1)
    text = UserText.last
    expect { post "/leer", params: { text: { body: " Me llevé el libro a casa.\n" } } }.not_to change(UserText, :count)
    expect(response).to redirect_to("/leer/#{text.id}")

    # sin oración: solo si lo que buscaste es un pedazo largo
    bare = role.captured_terms.create!(term: "casa")
    get "/terminos/#{bare.id}", params: { buscado: "casa" }
    expect(Nokogiri::HTML(response.body).at_css("form.aidict-read-this-form")).to be_nil
    get "/terminos/#{bare.id}", params: { buscado: "Se fue a su casa muy tarde" }
    expect(Nokogiri::HTML(response.body).at_css("form.aidict-read-this-form input[name='text[body]']")["value"]).to eq("Se fue a su casa muy tarde")
  end

  it "La pestaña Consumir y el avance de hoy (Entender) abre Leer, y pegar un texto cuenta para la racha" do
    get "/"
    page = Nokogiri::HTML(response.body)
    expect(page.at_css(".tabbar a[href='/leer'] span").text).to eq("Consume")
    expect(page.at_css(".home-today a.home-row[href='/leer']")).to be_present
    expect(page.at_css(".home-streak-count").text.strip).to eq("0 days")

    post "/leer", params: { text: { body: "Hola, ¿qué tal?" } }
    get "/leer/#{UserText.last.id}"
    expect(Nokogiri::HTML(response.body).at_css(".tabbar [aria-current=page] span").text).to eq("Consume")
    get "/"
    expect(Nokogiri::HTML(response.body).at_css(".home-streak-count").text.strip).to eq("1 day")
  end
end
