require "rails_helper"

# Consumir: pegar un texto y tocar sus palabras; las de tu mazo, marcadas sin IA.
RSpec.describe "Consumir", type: :request do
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

    get "/consumir"
    expect(Nokogiri::HTML(response.body).at_css("h1").text).to eq("Consume")

    post "/consumir", params: { content: { body: "¿Corriste ayer? Sí, corrí mucho.\nY hoy descanso." } }
    text = Content.last
    expect(response).to redirect_to("/consumir/#{text.id}")
    expect(text).to have_attributes(added_by: user, language: language, title: "¿Corriste ayer? Sí, corrí mucho.")
    expect(text.user_contents.sole).to have_attributes(user: user, kind: "input")

    get "/consumir/#{text.id}"
    page = Nokogiri::HTML(response.body)
    words = page.css("a.read-word")
    expect(words.map(&:text)).to eq(%w[Corriste ayer Sí corrí mucho Y hoy descanso])
    # la palabra lleva el texto y el número de su oración, no la oración (revisión de Michael a coco#90)
    href = CGI.unescape(words.first["href"])
    expect(href).to include("word=Corriste", "contenido=#{text.id}", "frase=0", "go=1")
    expect(href).not_to include("context")
    expect(CGI.unescape(words.last["href"])).to include("frase=2")
    # el inicio saca la oración del texto y la deja en el formulario, con el texto en un campo oculto
    get words.last["href"]
    form = Nokogiri::HTML(response.body)
    expect(form.at_css("textarea[name=context]").text.strip).to eq("Y hoy descanso.")
    expect(form.at_css("input[type=hidden][name=contenido]")["value"]).to eq(text.id.to_s)
    # mientras busca ya se puede volver al texto, en la oración tocada (Michael, revisión de coco#106)
    expect(form.at_css("#search-page > a.aidict-btn-back")["href"]).to eq("/consumir/#{text.id}#frase-2")
    # "Corriste" llega a correr por inflections, y correr está en el mazo; "corrí" no está en la lista
    expect(page.css("a.read-word--deck").map(&:text)).to eq(%w[Corriste])
    expect(page.css(".read-text p").size).to eq(2)
  end

  # Michael, 23/12/2026: desde una palabra no había cómo volver al texto (en el iPhone no hay "atrás"
  # del navegador, y el botón de la página llevaba a la lista)
  it "de una palabra a su página y de vuelta al texto, en su oración; guardar en la lista no lo pierde" do
    post "/consumir", params: { content: { body: "Hoy llueve. Me llevé el paraguas." } }
    text = Content.last
    get "/consumir/#{text.id}"
    page = Nokogiri::HTML(response.body)
    expect(page.css(".read-anchor").map { |a| a["id"] }).to eq(%w[frase-0 frase-1])
    link = page.css("a.read-word").find { |a| a.text == "llevé" }

    get link["href"]
    form = Nokogiri::HTML(response.body)
    expect(form.at_css("input[type=hidden][name=frase]")["value"]).to eq("1")
    post "/buscar", params: { word: "llevé", context: "Me llevé el paraguas.", mode: "meaning", contenido: text.id, frase: 1 }
    term = CapturedTerm.last
    expect(response.location).to include("contenido=#{text.id}", "frase=1")
    follow_redirect!
    back = Nokogiri::HTML(response.body).at_css("a.aidict-btn-back")
    expect(back["href"]).to eq("/consumir/#{text.id}#frase-1")
    expect(back.text).to include("Hoy llueve. Me llevé el")

    # guardar en la lista: sigues en la misma búsqueda, con el mismo "atrás"
    patch "/terminos/#{term.id}/lista", params: { buscado: "llevé", contenido: text.id, frase: 1 }
    follow_redirect!
    expect(Nokogiri::HTML(response.body).at_css("a.aidict-btn-back")["href"]).to eq("/consumir/#{text.id}#frase-1")

    # sin venir de un texto (o con uno ajeno), a la lista como siempre
    theirs = create(:content, user: create(:user), language: language, body: "Ajeno.")
    get "/terminos/#{term.id}", params: { buscado: "llevé", contenido: theirs.id, frase: 0 }
    expect(Nokogiri::HTML(response.body).at_css("a.aidict-btn-back")).to be_nil # una búsqueda sin texto: la barra de buscar
    get "/terminos/#{term.id}"
    expect(Nokogiri::HTML(response.body).at_css("a.aidict-btn-back")["href"]).to eq("/lista")
  end

  # Revisión de Michael a coco#99: la misma oración en dos contenidos reusa la respuesta de la primera
  # vez (que guarda el primer contenido). La carta es del contenido donde la hiciste.
  it "la carta es del contenido de ESTA búsqueda, aunque la respuesta venga de otro (o de ninguno)" do
    sentence = "Me llevé el paraguas."
    first_song = create(:content, user: user, language: language, body: "Primera canción. #{sentence}")
    second_song = create(:content, user: user, language: language, body: "Segunda canción. #{sentence}")
    make_card = lambda do |params|
      post "/buscar", params: { word: "llevé", context: sentence, mode: "meaning" }.merge(params)
      follow_redirect!
      link = Nokogiri::HTML(response.body).at_css("a.aidict-btn-primary[href*='/carta']")["href"]
      get link
      form = Nokogiri::HTML(response.body).at_css("form.aidict-cardopt")
      fields = form.css("input[type=hidden], textarea").to_h { |f| [ f["name"], f["value"] || f.text ] }
      post form["action"], params: fields
      card = Flashcard.last
      card.destroy # la entrada vuelve a la lista para la siguiente
      [ card, response ]
    end

    card, = make_card.call(contenido: first_song.id, frase: 1)
    expect(card.content).to eq(first_song)
    expect(AiResponse.count).to eq(1)

    card, done = make_card.call(contenido: second_song.id, frase: 1) # reusa la respuesta de la primera canción
    expect(AiResponse.count).to eq(1)
    expect(card.content).to eq(second_song)
    expect(card.context).to eq(sentence)
    expect(done).to redirect_to("/consumir/#{second_song.id}#frase-1") # de vuelta a leer

    card, = make_card.call({}) # la misma oración, buscada suelta en el diccionario
    expect(card.content).to be_nil

    # un contenido ajeno no cuenta
    theirs = create(:content, user: create(:user), language: language, body: sentence)
    card, = make_card.call(contenido: theirs.id)
    expect(card.content).to be_nil

    # desde la lista (sin búsqueda): el de la respuesta, donde se hizo esa búsqueda
    term = CapturedTerm.last
    get "/terminos/#{term.id}/carta"
    post "/terminos/#{term.id}/carta", params: { card_type: "definition", front: "a", back: "b", response_id: AiResponse.last.id }
    expect(Flashcard.last.content).to eq(first_song)
  end

  # Revisión de Michael a coco#99: volver atrás desde la carta, un error al crearla o volver a la palabra
  # después de una opción de "¿cómo digo?" no puede perder la búsqueda (y terminar en la primera canción)
  it "la búsqueda (respuesta, contenido, oración) viaja por toda la creación de la carta" do
    sentence = "Me llevé el paraguas."
    first_song = create(:content, user: user, language: language, body: "Primera canción. #{sentence}")
    second_song = create(:content, user: user, language: language, body: "Segunda canción. #{sentence}")
    post "/buscar", params: { word: "llevé", context: sentence, mode: "meaning", contenido: first_song.id, frase: 1 }
    post "/buscar", params: { word: "llevé", context: sentence, mode: "meaning", contenido: second_song.id, frase: 1 }
    follow_redirect! # la misma respuesta, reusada; esta búsqueda es de la segunda canción
    trail = { "contenido" => second_song.id.to_s, "frase" => "1", "respuesta" => AiResponse.last.id.to_s, "buscado" => "llevé" }
    query = ->(href) { Rack::Utils.parse_query(URI(href).query.to_s) }

    get Nokogiri::HTML(response.body).at_css("a.aidict-btn-primary[href*='/carta']")["href"]
    page = Nokogiri::HTML(response.body)
    expect(query.(page.at_css("a.aidict-btn-back")["href"])).to include(trail) # "← llevé"

    # atrás a la palabra: sigue siendo la búsqueda de la segunda canción
    get page.at_css("a.aidict-btn-back")["href"]
    term_page = Nokogiri::HTML(response.body)
    expect(term_page.css("a").map { |a| a["href"] }).to include("/consumir/#{second_song.id}#frase-1")
    get term_page.at_css("a.aidict-btn-primary[href*='/carta']")["href"]

    # un error (la carta sin texto): de vuelta a elegir, con la misma búsqueda
    form = Nokogiri::HTML(response.body).at_css("form.aidict-cardopt")
    fields = form.css("input[type=hidden], textarea").to_h { |f| [ f["name"], f["value"] || f.text ] }
    post form["action"], params: fields.merge("front" => " ")
    expect(query.(response.location)).to include(trail)
    follow_redirect!
    form = Nokogiri::HTML(response.body).at_css("form.aidict-cardopt")
    fields = form.css("input[type=hidden], textarea").to_h { |f| [ f["name"], f["value"] || f.text ] }
    expect { post form["action"], params: fields }.to change(Flashcard, :count).by(1)
    expect(Flashcard.last.content).to eq(second_song)

    # una opción de "¿cómo digo?" buscada en el diccionario (desde un texto se vuelve al texto, como arriba):
    # de vuelta a la palabra, en la misma búsqueda
    term = CapturedTerm.last
    from_dictionary = trail.slice("buscado", "respuesta").merge("contenido" => "")
    post "/terminos/#{term.id}/carta", params: from_dictionary.merge("card_type" => "term_translation", "front" => "llevar", "back" => "to take",
                                                                    "response_id" => trail["respuesta"], "extra" => { "option" => "to take" })
    expect(response.location).to start_with("http://www.example.com/terminos/#{term.id}?")
    expect(query.(response.location)).to include(from_dictionary)
  end

  # Michael, 23 y 24/12/2026: «Que al abrir Coco te den ganas de asomarte al mundo»
  it "«Sigue explorando» en el inicio: lo último que agregaste y después las lecturas de Coco que te faltan" do
    get "/" # chino: Coco no tiene lecturas; solo "pega algo nuevo"
    row = Nokogiri::HTML(response.body).at_css(".home-explore")
    expect(row.at_css(".cc-panel-title").text).to eq("Keep exploring")
    expect(row.css(".content-card").map { |c| c["class"] }).to eq([ "content-card content-card--add" ])
    expect(row.at_css("a.content-card--add")["href"]).to eq("/consumir?agregar=1")

    role.update!(language: create(:language, :español))
    get "/"
    row = Nokogiri::HTML(response.body).at_css(".home-explore")
    samples = SampleContent.for(language)
    expect(samples.size).to eq(3)
    expect(row.css(".content-card-title").map(&:text)).to eq(samples.map(&:title))
    expect(row.at_css(".content-card-meta").text.squish).to eq("Coco 2 min read") # el punto del medio lo pone el CSS
    # con su foto de portada (app/assets/images/samples), y el crédito al pie de la lectura
    expect(row.css("form .content-card--cover img.content-card-image").size).to eq(3)

    # tocar una lectura la agrega a tu biblioteca y la abre; ya no sale como lectura de Coco
    form = row.at_css("form")
    fields = form.css("input[type=hidden]").to_h { |f| [ f["name"], f["value"] ] }
    expect { post form["action"], params: fields }.to change(Content, :count).by(1)
    expect(response).to redirect_to("/consumir/#{Content.last.id}")
    expect(Content.last).to have_attributes(title: samples.first.title, source: "Coco", added_by: user)
    follow_redirect!
    expect(Nokogiri::HTML(response.body).at_css(".read-credit a").text).to eq("Photo: Matthew Stephenson on Unsplash")

    travel 1.minute do
      post "/consumir", params: { content: { body: "Hoy llueve mucho en la ciudad. Me llevé el paraguas.", source: "https://www.eldiario.es/algo" } }
    end
    create(:content, user: user, language: create(:language, :francés), body: "Il pleut.") # otro idioma: no sale
    get "/"
    row = Nokogiri::HTML(response.body).at_css(".home-explore")
    # primero las lecturas de Coco que faltan (las de foto, lo más invitador), después lo tuyo
    titles = row.css(".content-card-title, .content-card-quote").map(&:text)
    expect(titles.first(2)).to eq(samples.drop(1).map(&:title))
    links = row.css("a.content-card:not(.content-card--add)")
    expect(links.map { |c| c["href"] }).to eq(Content.inputs_of(user, language.id).map { |c| "/consumir/#{c.id}" })
    # sin título propio, un solo pedazo del texto (no la primera oración partida en título y subtítulo)
    expect(links.first.at_css(".content-card-title")).to be_nil
    expect(links.first.at_css(".content-card-quote").text).to eq("Hoy llueve mucho en la ciudad. Me llevé el paraguas.")
    expect(links.first.at_css(".content-card-source").text).to eq("eldiario.es") # de un enlace, solo el sitio
    expect(links.last.at_css(".content-card-title").text).to eq(samples.first.title)
    expect(row.css("form .content-card-title").map(&:text)).to eq(samples.drop(1).map(&:title))
    expect(row.at_css("form .content-card-excerpt")).to be_nil # con foto, sin pedazo del texto
  end

  it "Consumir es tu biblioteca: agregar algo nuevo a un toque, y las lecturas de Coco para empezar" do
    role.update!(language: create(:language, :español))
    get "/consumir"
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("details.library-add")["open"]).to be_nil
    expect(page.at_css(".library-add summary").text.squish).to eq("Add content")
    expect(page.at_css(".library-more summary").text).to eq("Add title and source")
    expect(page.at_css("input[type=submit]")["value"]).to eq("Start reading")
    expect(page.css(".library-title").map(&:text)).to eq([ "Discover" ]) # nada tuyo todavía
    expect(page.css(".content-grid .content-card-title").size).to eq(3)

    get "/consumir?agregar=1" # «Pega algo nuevo» del inicio: llega con el formulario abierto
    expect(Nokogiri::HTML(response.body).at_css("details.library-add")["open"]).not_to be_nil

    post "/consumir", params: { content: { body: "Hola", title: "Mi canción" } }
    get "/consumir"
    page = Nokogiri::HTML(response.body)
    expect(page.css(".library-title").map(&:text)).to eq([ "Discover", "Your library" ]) # primero lo invitador
    expect(page.at_css(".content-grid a.content-card .content-card-title").text).to eq("Mi canción")
  end

  # Revisión de Michael a coco#90 (24/12/2026): por su clave estable, no por el título ni el texto
  it "una lectura de Coco se reconoce por su clave: tocarla otra vez reabre la tuya, aunque cambie el título" do
    role.update!(language: create(:language, :español))
    sample = SampleContent.for(language).first
    expect { post "/consumir", params: { sample: sample.key } }.to change(Content, :count).by(1)
    mine = Content.last
    expect(mine).to have_attributes(sample_key: sample.key, title: sample.title, body: sample.body, added_by: user)

    allow(SampleContent).to receive(:for).and_wrap_original do |original, *args|
      original.call(*args).map { |s| s.key == sample.key ? s.with(title: "Otro título") : s }
    end
    expect { post "/consumir", params: { sample: sample.key } }.not_to change(Content, :count)
    expect(response).to redirect_to("/consumir/#{mine.id}")
    get "/consumir"
    expect(response.body).not_to include("Otro título") # no vuelve a «Descubre»

    # una clave de otro idioma (o inventada) no agrega nada
    expect { post "/consumir", params: { sample: "fr-baguette" } }.not_to change(Content, :count)
    expect(response).to redirect_to("/consumir")
  end

  it "sin texto no guarda y lo dice; solo ves tus textos" do
    post "/consumir", params: { content: { body: "  " } }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("Paste a text to read it.")

    other = create(:user, email: "otra@example.com", password: "secreto123")
    theirs = create(:content, user: other, language: language, body: "Hola")
    get "/consumir/#{theirs.id}"
    expect(response).to have_http_status(:not_found)
  end

  it "de una búsqueda a Leer sin volver a pegar: tu oración, o lo que buscaste si es largo; el mismo texto se reabre" do
    term = role.captured_terms.create!(term: "llevar")
    term.ai_responses.create!(response_json: {}, meta: { "context_sentence" => "Me llevé el libro a casa." })
    get "/terminos/#{term.id}", params: { buscado: "llevé" }
    form = Nokogiri::HTML(response.body).at_css("form.aidict-read-this-form[action='/consumir']")
    expect(form.at_css("button").text).to eq("Read this text")
    expect(form.at_css("input[name='content[body]']")["value"]).to eq("Me llevé el libro a casa.")

    expect { post "/consumir", params: { content: { body: "Me llevé el libro a casa." } } }.to change(Content, :count).by(1)
    text = Content.last
    expect { post "/consumir", params: { content: { body: " Me llevé el libro a casa.\n" } } }.not_to change(Content, :count)
    expect(response).to redirect_to("/consumir/#{text.id}")

    # sin oración: solo si lo que buscaste es un pedazo largo
    bare = role.captured_terms.create!(term: "casa")
    get "/terminos/#{bare.id}", params: { buscado: "casa" }
    expect(Nokogiri::HTML(response.body).at_css("form.aidict-read-this-form")).to be_nil
    get "/terminos/#{bare.id}", params: { buscado: "Se fue a su casa muy tarde" }
    expect(Nokogiri::HTML(response.body).at_css("form.aidict-read-this-form input[name='content[body]']")["value"]).to eq("Se fue a su casa muy tarde")
  end

  it "Consumir (la pestaña y el avance de hoy) abre Leer, y pegar un texto cuenta para la racha" do
    get "/"
    page = Nokogiri::HTML(response.body)
    expect(page.at_css(".tabbar a[href='/consumir'] span").text).to eq("Consume")
    expect(page.at_css(".home-today a.home-row[href='/consumir']")).to be_present
    expect(page.at_css(".home-streak-count").text.strip).to eq("0 days")

    post "/consumir", params: { content: { body: "Hola, ¿qué tal?" } }
    get "/consumir/#{Content.last.id}"
    expect(Nokogiri::HTML(response.body).at_css(".tabbar [aria-current=page] span").text).to eq("Consume")
    get "/"
    expect(Nokogiri::HTML(response.body).at_css(".home-streak-count").text.strip).to eq("1 day")
  end

  it "un texto largo sin puntos no repite su contenido en cada enlace" do
    body = (%w[palabra otra cosa más] * 880).join(" ") # ~3.500 palabras, casi 20.000 letras, una sola "oración"
    post "/consumir", params: { content: { body: body } }
    get "/consumir/#{Content.last.id}"
    expect(response.body.scan("palabra otra cosa").size).to eq(1) # solo en el título: cada palabra es su propio enlace
    expect(response.body).not_to include("context=")
    expect(response.body.bytesize).to be < 1_000_000 # antes: la oración entera en cada enlace, ~80 MB
  end

  it "la palabra, la oración y el texto no quedan en los logs" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter("word" => "llevar", "context" => "Mi chat privado", "content" => { "body" => "Mi chat" }, "contenido" => "12", "frase" => "3")
    expect(filtered).to eq("word" => "[FILTERED]", "context" => "[FILTERED]", "content" => { "body" => "[FILTERED]" }, "contenido" => "12", "frase" => "3")
  end
end
