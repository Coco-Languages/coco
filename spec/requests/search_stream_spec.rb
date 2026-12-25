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
    expect(head).to include('action="update"', 'target="search-page"', "test gloss for llevar", "Gap in your map")
    expect(head).not_to include("significado de prueba") # el matiz no va en la cabeza
    url = term_path(term, buscado: "llevar", respuesta: term.ai_responses.sole.id) # la respuesta exacta de esta búsqueda
    expect(visit).to include('action="visit"', "url=\"#{ERB::Util.h(url)}\"")
    expect(visit).not_to include("visit-action") # una búsqueda a mano avanza en el historial
  end

  it "una respuesta que llega entera (sin cabeza antes) igual se muestra en capas" do
    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
    term = CapturedTerm.last
    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" } # reciclada
    expect(response.body).not_to include('target="search-page"') # sin cabeza
    expect(response.body).to include("url=\"#{ERB::Util.h(term_path(term, buscado: 'llevar', de_una: 1, respuesta: term.ai_responses.sole.id))}\"")

    get term_path(term, buscado: "llevar", de_una: 1)
    expect(Nokogiri::HTML(response.body).at_css(".aidict-result")["data-controller"]).to eq("langview layered")
    expect(Nokogiri::HTML(response.body).at_css(".aidict-layered-wait[hidden]").text).to eq("The nuance is on its way…") # lo muestra el JS
    get term_path(term, buscado: "llevar") # con cabeza antes: solo el fundido corto
    expect(Nokogiri::HTML(response.body).at_css(".aidict-result")["data-controller"]).to eq("langview")
  end

  it "la cabeza ya trae el esqueleto de la página del término, así al llegar esa nada brinca" do
    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
    head = Nokogiri::HTML(response.body.split("</turbo-stream>").first)
    expect(head.at_css("details.aidict-newsearch:not([open]) form")).to be_present # el buscador, ya plegado
    expect(head.css(".aidict-result .aidict-result-top")).to be_present
    expect(head.at_css("details.aidict-newsearch + .aidict-your-sentence:has(+ .aidict-result)").text).to include("Llevo dos horas esperando.")

    get term_path(CapturedTerm.last, buscado: "llevar")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#search-page > details.aidict-newsearch + .aidict-your-sentence + .aidict-result.aidict-result--arrived")).to be_present
    get term_path(CapturedTerm.last) # desde la lista no hay nada que animar
    expect(response.body).not_to include("aidict-result--arrived")
  end

  it "si la IA falla después de la cabeza, vuelve el buscador abierto con el aviso" do
    allow_any_instance_of(CaptureSearch).to receive(:call) do |_, &block|
      block.call(AiDictionary.test_data("llevar"))
      raise AiDictionary::Error, "boom"
    end
    post "/buscar/vivo", params: { word: "llevar" }
    head, reopen, notice = response.body.split("</turbo-stream>")
    expect(head).to include('target="search-page"')
    expect(reopen).to include('action="replace"', 'target="search-page"', "aidict-btn-search")
    expect(reopen).not_to include("aidict-newsearch")
    expect(notice).to include('target="search-answer"', "The search failed")
  end

  it "sin oración avisa que el sentido puede no ser el buscado, en la cabeza y en la página" do
    post "/buscar/vivo", params: { word: "llevar", mode: "meaning" }
    term = CapturedTerm.last
    head, visit = response.body.split("</turbo-stream>").first(2)
    expect(head).to include("no telling which sense")
    expect(visit).to include("sin_oracion=1")

    get term_path(term, buscado: "llevar", sin_oracion: 1)
    expect(response.body).to include("no telling which sense")
  end

  it "con oración no hay aviso" do
    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
    expect(response.body).not_to include("no telling which sense", "sin_oracion")
  end

  it "muestra todos los registros y lo que quiere decir la forma, en la cabeza y en la página" do
    data = AiDictionary.test_data("pedo").merge("lemma" => "pedo", "register" => %w[vulgar slang], "form_translation" => "drunk (adj.)")
    allow(AiDictionary).to receive(:test_data).and_return(data)

    post "/buscar/vivo", params: { word: "pedos", context: "Ya andan bien pedos.", mode: "meaning" }
    head = response.body.split("</turbo-stream>").first
    expect(head).to include("⚠ Vulgar", "Slang", "pedos · drunk (adj.)")

    get term_path(CapturedTerm.last, buscado: "pedos")
    expect(response.body).to include("⚠ Vulgar", "Slang", "pedos · drunk (adj.)")
    get term_path(CapturedTerm.last) # en la lista, la forma de la entrada
    expect(response.body).to include("pedos · drunk (adj.)")
  end

  it "una respuesta guardada con un solo registro (string) sigue mostrándose" do
    term = role.captured_terms.create!(term: "no mames")
    term.ai_responses.create!(question: nil, response_json: AiDictionary.test_data("no mames").merge("register" => "vulgar"))
    get term_path(term)
    expect(response.body).to include("⚠ Vulgar")
  end

  it "la página va en capas: los botones antes de la definición, que se ve siempre y sin pliegue" do
    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
    term = CapturedTerm.last

    get term_path(term, buscado: "llevar")
    html = Nokogiri::HTML(response.body)
    expect(html.at_css("div.aidict-more")).to be_present
    expect(html.at_css(".aidict-more-toggle")).to be_nil # sin "Ocultar definición"
    expect(response.body.index("aidict-actions")).to be < response.body.index("aidict-more")
    expect(html.at_css("details.aidict-newsearch")).to be_present # el buscador, plegado en una barra
    expect(response.body).not_to include("aidict-chip--commonality") # la banda ya dice qué tan común es
    # la razón del veredicto va en el tooltip del chip, no repetida debajo
    expect(html.at_css(".aidict-chip--verdict")["data-tip"]).to eq("Basic for your level: a gap in your map")
    expect(html.css(".aidict-level-note").map(&:text)).not_to include("Basic for your level: a gap in your map")

    get term_path(term) # desde la lista, igual
    expect(Nokogiri::HTML(response.body).at_css("div.aidict-more")).to be_present
  end

  it "cuántos nativos lo entienden va junto a las etiquetas, con la región; no en \"¿cómo digo?\"" do
    data = AiDictionary.test_data("pedo").merge("region" => "México", "understood_by" => "many")
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/buscar/vivo", params: { word: "pedo", context: "Estaba bien pedo.", mode: "meaning" }
    expect(response.body.split("</turbo-stream>").first).to include("in México, most understand it, not all")

    allow(AiDictionary).to receive(:test_data).and_return(data.merge("detected_case" => "native_language", "word" => nil))
    post "/buscar/vivo", params: { word: "drunk", mode: "expression" }
    expect(response.body.split("</turbo-stream>").first).not_to include("understands it")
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

  it "un error inesperado con el stream abierto se reporta (Sentry) y se avisa en la página" do
    allow(CaptureSearch).to receive(:new).and_raise(NoMethodError, "bug")
    expect(Rails.error).to receive(:report).with(an_instance_of(NoMethodError), handled: false)
    post "/buscar/vivo", params: { word: "llevar" }
    expect(response.body).to include("search-answer", "The search failed")
  end

  # Revisión de Michael a coco#90: buscar A, luego B, luego A otra vez reusa la fila de A (no inserta),
  # que no es la última. La página debe mostrar la oración de A y sacar las cartas de A.
  it "A → B → A: la página usa la respuesta exacta de esta búsqueda" do
    a = "Llevo dos horas esperando."
    b = "Me llevé el libro a casa."
    post "/buscar/vivo", params: { word: "llevar", context: a, mode: "meaning" }
    term = CapturedTerm.last
    first = term.ai_responses.sole
    # B en la misma entrada, más nueva que A
    term.ai_responses.create!(response_json: first.response_json, meta: first.meta.merge("context_sentence" => b, "lookup_key" => "b"),
                              created_at: 1.minute.from_now)
    # A otra vez: CaptureSearch reusa la fila de A (no inserta) y el visit lleva SU id
    post "/buscar/vivo", params: { word: "llevar", context: a, mode: "meaning" }
    expect(term.ai_responses.count).to eq(2)
    url = CGI.unescapeHTML(response.body[/url="([^"]+)"/, 1])
    expect(url).to include("respuesta=#{first.id}")

    get url
    page = Nokogiri::HTML(response.body)
    expect(page.at_css(".aidict-your-sentence").text).to include(a)
    expect(page.at_css(".aidict-your-sentence").text).not_to include(b)
    expect(page.at_css("form.aidict-read-this-form input[name='content[body]']")["value"]).to eq(a)
    expect(page.at_css("a[href*='/carta']")["href"]).to include("respuesta=#{first.id}")

    # una respuesta de otra entrada no se usa: vuelve a lo de siempre
    other = CapturedTerm.create!(user: create(:user), language: term.language, term: "otra")
    stranger = other.ai_responses.create!(response_json: {}, meta: { "context_sentence" => "ajena" })
    get term_path(term, buscado: "llevar", respuesta: stranger.id)
    expect(response.body).not_to include("ajena")
  end

  it "desde Consumir: guarda de qué contenido salió (solo si está en tu biblioteca y es de tu idioma) y reemplaza el paso en el historial" do
    mine = create(:content, user: user, language: role.language, body: "Llevo dos horas esperando.")
    theirs = create(:content, user: create(:user), language: role.language, body: "Llevo dos horas esperando.")
    other_language = create(:content, user: user, language: create(:language, :francés), body: "J'attends depuis deux heures.")

    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning", contenido: mine.id, reemplazar: 1 }
    expect(AiResponse.last.content).to eq(mine)
    expect(response.body).to include('visit-action="replace"')
    # la cabeza también trae «← Volver a…», arriba de todo como en la página del término
    head = Nokogiri::HTML(response.body.split("</turbo-stream>").first[/<template>(.*)<\/template>/m, 1])
    expect(head.at_css("a.aidict-btn-back")["href"]).to eq("/consumir/#{mine.id}")
    expect(head.at_css("body > :first-child")["class"]).to eq("aidict-btn-back")

    [ theirs, other_language ].each_with_index do |text, i|
      post "/buscar/vivo", params: { word: "llevar", context: "Otra oración #{i}.", mode: "meaning", contenido: text.id }
      expect(AiResponse.last.content_id).to be_nil
    end
  end
end

RSpec.describe "POST /api/v1/ai_dictionary/search_stream", type: :request do
  let(:language_role) { create(:user_language, :student, fluency_level: 4) }
  let!(:user) { language_role.user }

  before { user.user_languages.create!(native: true, language_id: create(:language, :inglés).id) }

  def lines = response.body.lines.map { |line| JSON.parse(line) }

  it "manda la cabeza y luego lo mismo que search" do
    post "/api/v1/ai_dictionary/search_stream",
         params: { word_or_phrase: "llevar", context_sentence: "Llevo dos horas esperando." }, headers: valid_headers

    expect(response.media_type).to eq("application/x-ndjson")
    head, result = lines
    expect(head["head"]["captured_term"]).to include("term" => "llevar", "frequency_level" => 4,
                                                     "registers" => ["neutral"], "register" => "neutral",
                                                     "recommendation" => include("verdict" => "deck_now"))
    expect(head["head"]["response"]["short_gloss"]["translation"]).to eq("test gloss for llevar")
    expect(head["head"]["response"]).not_to have_key("meaning")
    expect(result["result"]["captured_term"]).to include("id" => CapturedTerm.last.id, "state" => "captured")
    expect(result["result"]["response"]["meaning"]).to be_present
  end

  it "si el término ya está en tu lista, la cabeza trae su banda guardada (la primera medición gana)" do
    language_role.captured_terms.create!(term: "llevar", frequency_level: 2)
    post "/api/v1/ai_dictionary/search_stream",
         params: { word_or_phrase: "llevar" }, headers: valid_headers # sin oración: la entrada sin acepción

    head, result = lines
    expect(head["head"]["captured_term"]["frequency_level"]).to eq(2)
    expect(result["result"]["captured_term"]["frequency_level"]).to eq(2)
  end

  it "avisa el error en la última línea" do
    allow(AiDictionary).to receive(:lookup).and_raise(AiDictionary::Error, "boom")
    post "/api/v1/ai_dictionary/search_stream", params: { word_or_phrase: "llevar" }, headers: valid_headers
    expect(lines.last).to have_key("error")
  end

  it "un error inesperado se reporta (Sentry) y se avisa en la última línea" do
    allow(CaptureSearch).to receive(:new).and_raise(NoMethodError, "bug")
    expect(Rails.error).to receive(:report).with(an_instance_of(NoMethodError), handled: false)
    post "/api/v1/ai_dictionary/search_stream", params: { word_or_phrase: "llevar" }, headers: valid_headers
    expect(lines.last).to have_key("error")
  end

  it "pide sesión" do
    post "/api/v1/ai_dictionary/search_stream", params: { word_or_phrase: "llevar" }
    expect(response).to have_http_status(:unauthorized)
  end
end
