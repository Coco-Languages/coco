require "rails_helper"

# El inicio de Paco (coco-hq/design/exports/2026-12-20, Main y TabBar): la búsqueda en una píldora, la
# racha, el avance de hoy (Entender, Comunicarte, Repasar) y la barra de cinco pestañas.
RSpec.describe "Inicio", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user, fluency_level: 4) }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  def page = Nokogiri::HTML(response.body)
  def row(label) = page.css(".home-today .home-row").find { |r| r.at_css(".cc-progress-head span").text == label }

  it "muestra la píldora de búsqueda, la racha, el avance de hoy, el menú y las cinco pestañas" do
    get "/"
    expect(page.at_css("a.home-trigger[href='/?focus=1']").text).to include("Search the dictionary")
    expect(page.at_css(".home-streak .cc-panel-title").text).to eq("Daily streak")
    expect(page.at_css(".home-streak-count").text.strip).to eq("0 days")
    expect(page.css(".cc-streak-day").size).to eq(7)
    expect(row("Consume").at_css("b").text).to eq("0/7")
    expect(row("Communicate").at_css("b").text).to eq("Soon")
    expect(row("Review").at_css("b").text).to eq("No cards yet")
    expect(page.css(".tabbar .tabbar-item span").map(&:text)).to eq(["Home", "My list", "Consume", "Communicate", "Review"])
    expect(page.at_css(".tabbar .tabbar-item--soon")["aria-disabled"]).to eq("true")
    expect(page.at_css(".tabbar [aria-current=page] span").text).to eq("Home")
    expect(page.at_css("dialog.home-menu form[action='/salir'] button").text).to eq("Log out")
    expect(page.at_css("dialog.home-menu .aidict-locale-switch")).to be_present
    expect(page.css(".aidict-locale-switch").size).to eq(1) # el del pie no sale en el inicio
  end

  it "Entender cuenta lo que guardas hoy contra tu meta, y la racha cuenta el día" do
    user.update!(daily_new_words_goal: 5)
    term = user.captured_terms.create!(language: role.language, term: "llevar")
    patch "/terminos/#{term.id}/lista"
    expect(term.reload.listed_at).to be_present
    first = term.listed_at
    patch "/terminos/#{term.id}/lista" # guardarla otra vez no la cuenta otra vez
    expect(term.reload.listed_at).to eq(first)

    get "/"
    expect(row("Consume").at_css("b").text).to eq("1/5")
    expect(row("Consume").at_css("[role=progressbar]")["aria-valuenow"]).to eq("1")
    expect(page.at_css(".home-streak-count").text.strip).to eq("1 day")
    expect(page.css(".cc-streak-day.is-today.is-done").size).to eq(1)
  end

  it "pasada la meta, se ve el número real y la barra para lectores de pantalla no pasa del máximo" do
    user.update!(daily_new_words_goal: 1)
    %w[llevar traer].each do |word|
      term = user.captured_terms.create!(language: role.language, term: word)
      patch "/terminos/#{term.id}/lista"
    end

    get "/"
    expect(row("Consume").at_css("b").text).to eq("2/1")
    bar = row("Consume").at_css("[role=progressbar]")
    expect([bar["aria-valuenow"], bar["aria-valuemax"], bar["aria-valuetext"]]).to eq(%w[1 1 2/1])
    expect(bar.at_css(".cc-progress-fill")["style"]).to include("width: 100%")
  end

  it "Repasar muestra las cartas de hoy, o si el mazo está vacío o espera a mañana" do
    card = role.flashcards.create!(card_type: "definition", front: "de madrugada", back: "b")
    get "/"
    expect(row("Review").at_css("b").text).to eq("0/1")
    expect(page.at_css(%(.home-row[href="/estudiar"] [role="progressbar"]))).to be_present

    card.update!(next_action_date: Fsrs.day_start + 3.days) # todo el mazo es para otro día
    get "/"
    expect(row("Review").at_css("b").text).to eq("Nothing today")

    card.update!(last_action_date: Time.current, next_action_date: Fsrs.day_start + 2.days) # la estudiaste hoy
    get "/"
    expect(row("Review").at_css("b").text).to eq("1/1")
  end

  it "la búsqueda está cerrada y llega abierta con ?word= (el Atajo de iOS) o ?focus=1" do
    get "/"
    expect(page.at_css(".home")["class"]).not_to include("home--searching")
    get "/", params: { word: "llevar", context: "Me llevé el libro." }
    expect(page.at_css(".home")["class"]).to include("home--searching")
    expect(page.at_css(".home-search input#word")["value"]).to eq("llevar")
    expect(page.at_css(".home-search textarea#context").text).to include("Me llevé el libro.")
    get "/", params: { focus: 1 }
    expect(page.at_css(".home")["class"]).to include("home--searching")
  end

  it "la búsqueda tiene las dos preguntas, y ¿Cómo se dice? cambia el contexto por la situación" do
    get "/", params: { focus: 1 }
    expect(page.css(".home-seg .cc-seg-opt").map { |o| o.text.strip }).to eq(["What does it mean?", "How do you say it?"])
    expect(page.at_css("input#word")["placeholder"]).to eq("Type the word or phrase in Mandarín")
    expect(page.at_css("label[for=context]").text).to eq("Context")
    get "/", params: { focus: 1, mode: "expression" }
    expect(page.at_css("input#mode_expression")["checked"]).to be_present
    expect(page.at_css("input#word")["placeholder"]).to eq("Type it in English")
    expect(page.at_css("label[for=context]").text).to eq("Situation")
    expect(page.at_css("input#mode_meaning")["data-context-label"]).to eq("Context")
  end

  it "si la IA falla después de la cabeza, vuelve un solo inicio (un fondo, un buscador)" do
    allow_any_instance_of(CaptureSearch).to receive(:call) do |_, &block|
      block.call(AiDictionary.test_data("llevar"))
      raise AiDictionary::Error, "boom"
    end
    post "/buscar/vivo", params: { word: "llevar" }
    _head, reopen = response.body.split("</turbo-stream>")
    fragment = Nokogiri::HTML(reopen[/<template>(.*)<\/template>/m, 1])
    expect(reopen).to include('action="replace"', 'target="search-page"')
    expect(fragment.css(".home").size).to eq(1)
    expect(fragment.css("#search-page").size).to eq(1)
    expect(fragment.css(".home--searching form input#word").size).to eq(1)
  end

  it "con ?go=1 (una palabra tocada en Consumir, el Atajo) va directo al esqueleto de la página del término" do
    get "/", params: { word: "llevar", context: "Me llevé el libro.", go: 1 }
    expect(page.at_css(".home")).to be_nil # ni el inicio ni el buscador abierto
    # el mismo esqueleto que la cabeza (searches/_head): barra plegada, tu oración, la palabra
    expect(page.at_css("#search-page > details.aidict-newsearch:not([open]) + .aidict-your-sentence + .aidict-result .aidict-term").text).to eq("llevar")
    expect(page.at_css(".aidict-your-sentence")["data-search-stale"]).to be_nil # la búsqueda no la esconde al arrancar
    expect(page.at_css(".aidict-result .aidict-nuance-coming").text).to eq("Searching…")
    # el formulario que se envía solo, con la palabra y la oración
    form = page.at_css("details form[data-search-go-value=true]")
    expect(form.at_css("input#word")["value"]).to eq("llevar")
    expect(form.at_css("textarea#context").text).to include("Me llevé el libro.")
    expect(page.at_css(".tabbar [aria-current=page] span").text).to eq("Consume")
    expect(page.at_css("a.aidict-btn-back")).to be_nil # sin texto de Consumir no hay a dónde volver
  end

  it "con ?go=1 no carga el inicio (racha, repaso, mapa, Sigue explorando)" do
    expect(DailyActivity).not_to receive(:new)
    expect(LanguageMap).not_to receive(:new)
    get "/", params: { word: "llevar", go: 1 }
    expect(response).to have_http_status(:ok)
  end

  it "si la IA falla en una búsqueda que arrancó sola, vuelve el inicio con el buscador abierto" do
    allow(AiDictionary).to receive(:lookup).and_raise(AiDictionary::Error, "boom")
    post "/buscar/vivo", params: { word: "llevar", reemplazar: "1" }
    reopen, notice = response.body.split("</turbo-stream>")
    expect(reopen).to include('action="replace"', 'target="search-page"')
    expect(Nokogiri::HTML(reopen[/<template>(.*)<\/template>/m, 1]).css(".home--searching form input#word").size).to eq(1)
    expect(notice).to include('target="search-answer"', "The search failed")
  end

  it "sin palabra en la URL no pone el cursor en la búsqueda (no abre el teclado); con ?word= sí" do
    get "/"
    expect(page.at_css("input#word[autofocus]")).to be_nil
    get "/", params: { word: "llevar" }
    expect(page.at_css("input#word[autofocus]")).to be_present
  end

  it "el resultado de una búsqueda marca la pestaña Entender" do
    term = user.captured_terms.create!(language: role.language, term: "llevar")
    get "/terminos/#{term.id}", params: { buscado: "llevar" }
    expect(page.at_css(".tabbar [aria-current=page] span").text).to eq("Consume")
    get "/terminos/#{term.id}"
    expect(page.at_css(".tabbar [aria-current=page] span").text).to eq("My list")
  end

  describe "«Tu mapa del idioma»" do
    def map = page.at_css(".home-map")
    def shown_band = map.css(".home-map-band").reject { |b| b["hidden"] }

    it "abre en el nivel 1 aunque tengas nivel, con los cien puntos vacíos y sin porcentajes" do
      get "/"
      expect(map.at_css(".cc-panel-title").text).to eq("Your language map")
      expect(map.at_css(".home-map-chip [data-language-map-target=chip]").text).to eq("Level 1")
      expect(map.css("select[name=mapa] option").size).to eq(10)
      expect(map.at_css("select[name=mapa] option[selected]").text).to eq("Level 1 · Essential · 1–100")
      expect(shown_band.size).to eq(1)
      expect(shown_band.first["data-level"]).to eq("1")
      expect(shown_band.first.at_css(".home-map-figure").text.squish).to eq("100 words · Essential · 1–100")
      expect(map.css(".home-map-dots").size).to eq(1) # una sola rejilla compartida mientras no hay datos
      expect(map.at_css(".home-map-dots").key?("hidden")).to be(false)
      expect(map.css(".home-map-dots .home-map-dot.is-todo").size).to eq(100)
      expect(map.css(".home-map-dots .is-mastered, .home-map-dots .is-reviewing")).to be_empty
      expect(map.css(".home-map-band, .home-map-legend").text).not_to include("%")
      expect(map.css(".home-map-legend li").map(&:text)).to eq(["Mastered", "In review", "Not seen yet"])
      expect(map.at_css("p.home-map-soon").text).to include("An empty dot doesn't mean")
      expect(map.at_css("details.home-map-how summary").text).to eq("How does it work?")
    end

    it "sin JS, ?mapa=N muestra esa banda, y la 10 es una línea sin puntos" do
      get "/", params: { mapa: 10 }
      expect(shown_band.first["data-level"]).to eq("10")
      expect(map.at_css(".home-map-dots").key?("hidden")).to be(true)
      expect(shown_band.first.text).to include("every word after the 20,000 most frequent")
    end
  end
end
