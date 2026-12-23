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
    expect(response.body).to include("Paste something real")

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

  # Michael, 23/12/2026: «Que al abrir Coco te den ganas de asomarte al mundo»
  it "«Sigue explorando» en el inicio: un ejemplo si no tienes nada; después, lo último que agregaste" do
    get "/" # chino: Coco no tiene ejemplo; solo "pega algo nuevo"
    row = Nokogiri::HTML(response.body).at_css(".home-explore")
    expect(row.at_css(".cc-panel-title").text).to eq("Keep exploring")
    expect(row.css(".home-explore-card").map { |c| c["class"] }).to eq([ "home-explore-card home-explore-card--add" ])

    role.update!(language: create(:language, :español))
    get "/"
    row = Nokogiri::HTML(response.body).at_css(".home-explore")
    sample = SampleContent.for(language)
    expect(row.at_css(".home-explore-name").text).to eq(sample.title)
    expect(row.at_css(".home-explore-chip").text).to eq("Sample")

    # tocar el ejemplo lo agrega a tu biblioteca y lo abre
    form = row.at_css("form")
    fields = form.css("input[type=hidden]").to_h { |f| [ f["name"], f["value"] ] }
    expect { post form["action"], params: fields }.to change(Content, :count).by(1)
    expect(response).to redirect_to("/consumir/#{Content.last.id}")
    expect(Content.last).to have_attributes(title: sample.title, source: "Coco", added_by: user)

    travel 1.minute do
      post "/consumir", params: { content: { body: "Hoy llueve mucho en la ciudad. Me llevé el paraguas.", source: "Mi diario" } }
    end
    create(:content, user: user, language: create(:language, :francés), body: "Il pleut.") # otro idioma: no sale
    get "/"
    row = Nokogiri::HTML(response.body).at_css(".home-explore")
    cards = row.css("a.home-explore-card:not(.home-explore-card--add)")
    expect(cards.map { |c| c.at_css(".home-explore-name").text }).to eq([ "Hoy llueve mucho en la ciudad.…", sample.title ])
    expect(cards.first["href"]).to eq("/consumir/#{Content.inputs_of(user, language.id).first.id}")
    expect(cards.first.at_css(".home-explore-excerpt").text).to eq("Me llevé el paraguas.") # sin repetir el título
    expect(cards.first.at_css(".home-explore-source").text).to eq("Mi diario")
    expect(row.at_css(".home-explore-chip")).to be_nil # ya no hay ejemplo
    expect(row.at_css("a.home-explore-card--add")["href"]).to eq("/consumir")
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
