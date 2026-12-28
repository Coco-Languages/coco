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
    expect(head).to include('action="replace"', 'target="search-page"', "test gloss for llevar", "Gap in your map")
    expect(head).not_to include("significado de prueba") # el matiz no va en la cabeza
    url = term_path(term, buscado: "llevar", respuesta: term.ai_responses.sole.id) # la respuesta exacta de esta búsqueda
    expect(visit).to include('action="visit"', "url=\"#{ERB::Util.h(url)}\"")
    expect(visit).not_to include("visit-action") # una búsqueda a mano avanza en el historial
  end

  it "una respuesta que llega entera (sin cabeza antes) se ve toda al instante: sin pausa ni fundido" do
    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
    term = CapturedTerm.last
    post "/buscar/vivo", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" } # reciclada
    expect(response.body).not_to include('target="search-page"') # sin cabeza
    expect(response.body).to include("url=\"#{ERB::Util.h(term_path(term, buscado: 'llevar', de_una: 1, respuesta: term.ai_responses.sole.id))}\"")

    get term_path(term, buscado: "llevar", de_una: 1)
    expect(Nokogiri::HTML(response.body).at_css(".aidict-result--arrived")).to be_nil
    expect(response.body).not_to include("The nuance is on its way…")
    get term_path(term, buscado: "llevar") # con cabeza antes: solo el fundido corto
    expect(Nokogiri::HTML(response.body).at_css(".aidict-result--arrived")).to be_present
  end

  describe "¿cómo digo?" do
    def option(phrase, **extra)
      { "target_phrase" => phrase, "native_translation" => "back: #{phrase}", "fit" => "exact" }.merge(extra.stringify_keys)
    end

    it "la primera opción llega con la cabeza y las demás se suman a la lista, sin anunciar un matiz" do
      full = AiDictionary.test_data("overwhelmed").merge("detected_case" => "native_language", "lemma" => nil, "meaning" => nil,
                                                         "short_gloss" => { "disambiguator" => "", "translation" => "" })
      notes = { usage_note_target_lang: "Nota.", usage_note_native_lang: "Note.", frequency_level: 5, registers: [ "neutral" ],
                region: "", sentence_in_target: "Estoy abrumado." }
      options = [ option("abrumado", **notes), option("agobiado", **notes) ]
      allow(AiDictionary).to receive(:lookup) do |**, &on_head|
        head = full.slice(*AiDictionary::HEAD_KEYS)
        on_head.call(head.merge("translation_options" => [ option("abrumado") ]))
        on_head.call(head.merge("translation_options" => options))
        AiDictionary::Result.new(full.merge("translation_options" => options), {})
      end
      post "/buscar/vivo", params: { word: "overwhelmed", mode: "expression" }

      head, more, visit = response.body.split("</turbo-stream>").first(3)
      expect(head).to include('target="search-page"', "abrumado", "back: abrumado", "More details on the way…")
      expect(head).not_to include("The nuance is on its way", "mode=meaning") # sin enlaces hasta que llega entera
      # el lugar de los botones ya está apartado: al llegar, las opciones no se mueven
      expect(Nokogiri::HTML(head).css(".aidict-option-pending").map(&:text)).to eq([ "Add to deck", "See entry →" ])
      expect(more).to include('target="search-options"', "agobiado", "Estoy abrumado.", "Looking for other options…")
      expect(visit).to include('action="visit"')
      get CGI.unescapeHTML(visit[/url="([^"]+)"/, 1])
      expect(response.body).to include("agobiado", "See entry")
      expect(response.body).not_to include("aidict-result--arrived") # las opciones ya estaban a la vista
    end
  end

  it "sin gloss ni opciones (otro idioma), la cabeza no anuncia un matiz" do
    data = AiDictionary.test_data("danke").merge("detected_case" => "other_language", "short_gloss" => { "disambiguator" => "", "translation" => "" })
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/buscar/vivo", params: { word: "danke" }
    expect(response.body).to include("Searching…")
    expect(response.body).not_to include("The nuance is on its way")
  end

  # "had" en "He had his car stolen yesterday" (AiResponse 258, Michael 2026-12-25)
  it "enseña la frase de tu oración y su traducción, en la cabeza y en la página, sin repetirla en un aviso" do
    data = AiDictionary.test_data("had").merge("analyzed_unit" => "had his car stolen", "lemma" => "have something done",
                                               "form_translation" => "le robaron el coche")
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/buscar/vivo", params: { word: "had", context: "He had his car stolen yesterday.", mode: "meaning" }
    head = Nokogiri::HTML(response.body.split("</turbo-stream>").first)
    url = CGI.unescapeHTML(response.body[/url="([^"]+)"/, 1])
    get url
    page = Nokogiri::HTML(response.body)
    get term_path(CapturedTerm.last)
    list = Nokogiri::HTML(response.body)
    [ head, page, list ].each do |html|
      expect(html.at_css(".aidict-term").text).to eq("have something done")
      # debajo de tu oración, sin «Aquí»: la oración junto a su traducción, el término junto a su gloss (Michael, 2026-12-28)
      expect(html.at_css(".aidict-your-sentence .aidict-sentence-pair .aidict-here-text").text).to eq("had his car stolen")
      expect(html.at_css(".aidict-your-sentence .aidict-here-translation").text).to eq("le robaron el coche")
      expect(html.at_css(".aidict-result .aidict-here, .aidict-result-top .aidict-label")).to be_nil
      expect(html.at_css(".aidict-term-form, .aidict-unit-notice")).to be_nil
    end

    # la misma oración otra vez (reciclada de su acepción) conserva la frase
    post "/buscar/vivo", params: { word: "had", context: "He had his car stolen yesterday.", mode: "meaning" }
    get CGI.unescapeHTML(response.body[/url="([^"]+)"/, 1])
    expect(response.body).to include("had his car stolen</span>", "le robaron el coche")
  end

  # en «¿cómo digo?» tu oración está en tu idioma: su 🔊 va con esa voz, no la del meta (Michael, 2026-12-28)
  it "«¿cómo digo?»: el 🔊 de tu oración usa tu idioma" do
    data = AiDictionary.test_data("benefits").merge("detected_case" => "native_language", "lemma" => nil, "meaning" => nil,
                                                    "short_gloss" => { "disambiguator" => "", "translation" => "" })
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/buscar/vivo", params: { word: "unemployment benefits", context: "I applied for unemployment benefits", mode: "expression" }
    head = Nokogiri::HTML(response.body.split("</turbo-stream>").first)
    native = user.native_language.code
    expect(head.at_css(".aidict-your-sentence [data-speak-lang-value]")["data-speak-lang-value"]).to eq(native)
    get CGI.unescapeHTML(response.body[/url="([^"]+)"/, 1])
    expect(Nokogiri::HTML(response.body).at_css(".aidict-your-sentence [data-speak-lang-value]")["data-speak-lang-value"]).to eq(native)
  end

  # sin oración no hay línea de «Tu oración»: la frase y su traducción siguen debajo del término, con «Aquí»
  it "sin oración, la frase buscada y su traducción van en la tarjeta" do
    data = AiDictionary.test_data("had his car stolen").merge("analyzed_unit" => "had his car stolen", "lemma" => "have something done",
                                                              "form_translation" => "le robaron el coche")
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/buscar/vivo", params: { word: "had his car stolen", mode: "meaning" }
    head = Nokogiri::HTML(response.body.split("</turbo-stream>").first)
    expect(head.at_css(".aidict-sentence-pair")).to be_nil
    expect(head.at_css(".aidict-result-top .aidict-here .aidict-here-text").text).to eq("had his car stolen")
    expect(head.at_css(".aidict-result-top .aidict-here-translation").text).to eq("le robaron el coche")
    expect(head.at_css(".aidict-result-top .aidict-here .aidict-label").text).to eq("Here")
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
    expect(head.at_css("#search-page > :first-child")["class"]).to eq("aidict-btn-back")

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

RSpec.describe "search_stream: la forma vista (seen)", type: :request do
  let(:language_role) { create(:user_language, :student, fluency_level: 4) }
  let!(:user) { language_role.user }

  it "va en la cabeza y en el resultado" do
    data = AiDictionary.test_data("had").merge("analyzed_unit" => "had his car stolen", "lemma" => "have something done",
                                               "form_translation" => "le robaron el coche")
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/api/v1/ai_dictionary/search_stream",
         params: { word_or_phrase: "had", context_sentence: "He had his car stolen yesterday." }, headers: valid_headers
    head, result = response.body.lines.map { |line| JSON.parse(line) }
    here = { "text" => "had his car stolen", "translation" => "le robaron el coche" }
    expect(head["head"]["seen"]["here"]).to eq(here)
    expect(result["result"]["seen"]["here"]).to eq(here)
  end
end

RSpec.describe "Lo que tardó en verse la respuesta (AiResponse#record_client_timing)", type: :request do
  let(:language_role) { create(:user_language, :student) }
  let!(:user) { language_role.user }
  let(:answer) { AiResponse.create!(user: user, language: language_role.language, source: "generated", response_json: {}, meta: { "model" => "m" }) }

  def report(**timing) = post("/api/v1/ai_dictionary/timing", params: { response_id: answer.id, surface: "popover", **timing }, headers: valid_headers)

  it "se guarda en meta junto a lo demás, solo la primera vez" do
    report(first_useful: 2.314, complete: 7.1)
    expect(response).to have_http_status(:no_content)
    report(first_useful: 0.1, complete: 0.2) # repetir la búsqueda reusa la fila
    expect(answer.reload.meta).to eq("model" => "m", "client_first_useful_seconds" => 2.31, "client_complete_seconds" => 7.1, "client_surface" => "popover")
  end

  it "no en una fila vieja, ni en la de otra persona, ni con un tiempo o un lugar imposibles" do
    report(first_useful: 1, complete: 9999)
    report(first_useful: 1, complete: 2, surface: "otro")
    answer.update!(created_at: 1.hour.ago)
    report(first_useful: 1, complete: 2)
    answer.update!(created_at: Time.current, user: create(:user))
    report(first_useful: 1, complete: 2)
    expect(answer.reload.meta).to eq("model" => "m")
  end

  it "desde la web" do
    user.update!(password: "secreto123")
    post "/entrar", params: { email: user.email, password: "secreto123" }
    post "/buscar/tiempo", params: { respuesta: answer.id, primera: "", completa: "0.4" }
    expect(answer.reload.meta).to eq("model" => "m", "client_complete_seconds" => 0.4, "client_surface" => "web")
  end
end
