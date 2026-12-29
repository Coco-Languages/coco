require "rails_helper"

# La bienvenida v4 de Paco (OnboardingController), con las decisiones de Michael del 21/12.
RSpec.describe "Bienvenida", type: :request do
  let!(:user) { create(:user, email: "ana@example.com", password: "secreto123") }

  def page = Nokogiri::HTML(response.body)
  def sign_in = post("/entrar", params: { email: "ana@example.com", password: "secreto123" })

  it "la portada: sin cuenta, la historia y entrar o crear cuenta; con sesión, al inicio" do
    get "/hola"
    expect(page.at_css("h1").text.squish).to eq("Aprende con lo que ya vives")
    expect(page.at_css(".ob-fan-term--big").text).to eq("figure out") # en español se ve la de inglés
    expect(page.css(".ob-actions a.cc-btn").map { |a| a["href"] }).to eq(["/registro", "/entrar"])

    get "/hola", params: { locale: "en" }
    expect(page.at_css("h1").text.squish).to eq("Learn from the life you already live")
    expect(page.at_css(".ob-fan-term--big").text).to eq("me cayó el veinte")

    sign_in
    get "/hola"
    expect(response).to redirect_to("/")
  end

  it "una cuenta sin idiomas va a la bienvenida, que empieza por tu idioma y sin barra de pestañas" do
    sign_in
    expect(response).to redirect_to("/") # el inicio...
    get "/"
    expect(response).to redirect_to("/bienvenida") # ...la manda a la bienvenida
    get "/bienvenida"
    expect(page.at_css("[data-step=native] h1").text).to eq("¿Cuál es tu idioma?")
    expect(page.css(".ob-option--native").map { |a| a["href"] }).to eq(["/bienvenida?locale=es&native=es", "/bienvenida?locale=en&native=en", "/bienvenida?locale=fr&native=fr"])
    expect(page.at_css("[data-step=native] .cc-btn-primary")["disabled"]).to be_present
    expect(page.at_css(".tabbar")).to be_nil
  end

  it "elegir tu idioma recarga la bienvenida en ese idioma, con lo que aprendes ya elegido" do
    sign_in
    get "/bienvenida", params: { native: "es", locale: "es" }
    expect(page.at_css(".ob")["data-onboarding-step-value"]).to eq("1") # sigue en "el porqué"
    expect(page.at_css("[data-step=world] h1").text.squish).to eq("Un idioma se aprende en su mundo")
    expect(page.at_css("input#learn")["value"]).to eq("en")
    expect(page.at_css(".ob")["data-learn"]).to eq("en")
    expect(page.at_css(".ob-option--learn[data-code=es]")["disabled"]).to be_present # tu idioma
    expect(page.css(".ob-level").size).to eq(10)
    expect(page.at_css(".ob-level.is-on .ob-level-name").text).to eq("Me defiendo")
    # sin la promesa del 95 % (Michael, 21/12): solo los minutos
    expect(page.at_css("[data-step=daily]").text).not_to include("95")
    # el diagrama de Paco del 21/12: la línea de "justo antes de olvidarla" y su leyenda
    magic = page.at_css("[data-step=magic]")
    expect(magic.css(".ob-magic-legend > span").size).to eq(2)
    expect(magic.css("circle").size).to eq(7)
    expect(page.at_css("[data-step=daily] .ob-total")).to be_present

    get "/bienvenida", params: { native: "fr", locale: "fr" }
    expect(page.at_css("input#learn")["value"]).to be_blank # en francés no se adivina: lo eliges
    expect(page.at_css("[data-step=learn] .cc-btn-primary")["disabled"]).to be_present
  end

  it "al terminar guarda tus idiomas, tu nivel, tu meta y el idioma de la app" do
    sign_in
    post "/bienvenida", params: { native: "es", learn: "en", level: "8", daily_new_words_goal: "12", app_in_target: "1" }
    expect(response).to redirect_to("/bienvenida/primera-carta")
    user.reload
    expect(user.native_language.code).to eq("es")
    expect(user.active_language.language.code).to eq("en")
    expect(user.active_language.fluency_level).to eq(8)
    expect(user.daily_new_words_goal).to eq(12)
    expect(cookies[:locale]).to eq("en") # Coco en el idioma que aprendes

    get "/bienvenida"
    expect(response).to redirect_to("/") # ya la terminaste
  end

  it "no acepta el mismo idioma ni uno que no se ofrece" do
    sign_in
    post "/bienvenida", params: { native: "es", learn: "es", level: "3", daily_new_words_goal: "7" }
    expect(response).to redirect_to("/bienvenida?native=es")
    post "/bienvenida", params: { native: "es", learn: "de", level: "3", daily_new_words_goal: "7" }
    expect(user.reload.user_languages).to be_empty
  end

  it "«Añadir mi primera carta» la deja lista para repasar ya, y cuenta para Consumir y la racha" do
    sign_in
    post "/bienvenida", params: { native: "es", learn: "en", level: "4", daily_new_words_goal: "7", app_in_target: "0" }
    get "/bienvenida/primera-carta"
    expect(page.at_css(".ob-final-term").text).to eq("figure out")
    expect(page.at_css(".ob-final-card .reading-sm").text).to eq("entender, resolver")
    expect(page.css(".ob-final-chips .cc-chip").map(&:text)).to eq(["Inglés", "Nivel 4 · A2", "7 palabras al día"])
    expect(page.at_css("form[action='/bienvenida/primera-carta'] button").text).to eq("Añadir mi primera carta")
    expect(page.at_css(".ob-actions a").text).to eq("Ya conozco esta expresión")

    post "/bienvenida/primera-carta"
    expect(response).to redirect_to("/")
    card = user.reload.flashcards.sole
    expect(card).to have_attributes(front: "Por fin lo entendí.", back: "I finally figured it out.", card_type: "phrase_translation")
    expect(card.captured_term).to have_attributes(term: "figure out", state: "learned")
    expect(user.active_language.flashcards.due).to include(card)

    activity = DailyActivity.new(user, user.active_language)
    expect(activity.new_words_count).to eq(1)
    expect(activity.streak).to eq(1)

    post "/bienvenida/primera-carta" # dos veces: sigue siendo una
    expect(user.flashcards.count).to eq(1)
  end

  it "«Ya conozco esta expresión» va al inicio sin carta; en español aprendes «me cayó el veinte»" do
    sign_in
    post "/bienvenida", params: { native: "en", learn: "es", level: "2", daily_new_words_goal: "5", app_in_target: "0" }
    get "/bienvenida/primera-carta"
    expect(page.at_css(".ob-final-term").text).to eq("me cayó el veinte")
    expect(page.at_css(".ob-actions a")["href"]).to eq("/")
    get "/"
    expect(response).to have_http_status(:ok)
    expect(user.flashcards.count).to eq(0)
  end
end
