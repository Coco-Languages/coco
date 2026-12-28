require "rails_helper"

# El diccionario que crece por acepciones (coco-hq/docs/diccionario-por-acepciones.md).
RSpec.describe "Diccionario por acepciones", type: :request do
  let(:user_language) { create(:user_language, :student) }
  let!(:user) { user_language.user }
  let(:headers) { valid_headers }

  before { user.user_languages.create!(native: true, language: create(:language, :inglés)) }

  def search(word, context, as: headers, **extra)
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: word, context_sentence: context, **extra }, headers: as
  end

  # el selector elige la primera candidata (o ninguna con choice 0)
  def picker_chooses(choice)
    allow(SensePicker).to receive(:pick_sense) do |candidates:, **|
      [ choice.positive? ? candidates[choice - 1] : nil,
        { "picker_choice" => choice, "picker_model" => "test-picker", "picker_candidates" => candidates.map(&:id) } ]
    end
  end

  def other_user(email)
    other = create(:user, email: email)
    other.user_languages.create!(active: true, native: false, language: user_language.language)
    other.user_languages.create!(native: true, language: Language.find_by(code: "en"))
    { "Authorization" => "Bearer #{ApiToken.issue(other)}" }
  end

  it "la primera búsqueda en contexto crea la acepción, con esa oración como primer ejemplo" do
    search("banco", "Me senté en el banco del parque.")

    sense = Sense.last
    expect(sense.lemma_text).to eq("banco")
    expect(sense.translation_for(Language.find_by(code: "en")).data["gloss_translation"]).to be_present
    expect(sense.language).to eq(user_language.language)
    expect(sense.sense_examples.pluck(:sentence)).to eq([ "Me senté en el banco del parque." ])
    expect(CapturedTerm.last.sense).to eq(sense)
    expect(CapturedTerm.last.ai_responses.last.meta["sense_id"]).to eq(sense.id)
    expect(json[:sense][:id]).to eq(sense.id)
    expect(json[:sense][:examples]).to eq([]) # la oración que estás viendo no se repite
    expect(json[:sense][:rejectable]).to be(false)
  end

  it "cada dato en un solo lugar: la acepción (meta), su traducción (nativo) y el ejemplo (lo de su oración)" do
    answer = AiDictionary.test_response("banco").data
    answer["meaning"].each_value do |version|
      version["base_meaning"] = "una banca larga"
      version["base_connection"] = "los cambistas trabajaban en una"
      version["contextual_meaning"] = "Aquí: el del parque."
    end
    allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(answer, {}))
    search("banco", "Me senté en el banco del parque.")

    sense = Sense.last
    expect(sense.data.dig("meaning", "target_language_version")).to eq(
      "primary_meaning" => "significado de prueba", "base_meaning" => "una banca larga", "base_connection" => "los cambistas trabajaban en una",
      "commonality" => "común", "example_sentences" => [ { "sentence" => "Oración de ejemplo." } ], "usage_note" => ""
    )
    expect(sense.data["short_gloss"]).to eq("disambiguator" => "(sentido de prueba)")
    expect(sense.data["understood_by"]).to eq("almost_all")
    expect(sense.translations.first.data).to eq(
      "gloss_translation" => "test gloss for banco", "primary_meaning" => "test meaning",
      "base_meaning" => "una banca larga", "base_connection" => "los cambistas trabajaban en una", "usage_note" => "",
      "example_translations" => [ "Example sentence." ]
    )
    example = sense.sense_examples.last
    expect([ example.contextual_meaning, example.contextual_meaning_native ]).to eq([ "Aquí: el del parque.", "Aquí: el del parque." ])
    expect(example.native_language).to eq(Language.find_by(code: "en"))

    # reusada en otra oración: la respuesta se arma igual que una completa, con la nota que escribió el selector
    allow(SensePicker).to receive(:pick_sense) do |candidates:, **|
      [ candidates.first, { "picker_choice" => 1, "picker_candidates" => candidates.map(&:id) },
        { "target" => "Aquí: de madera, junto al lago.", "native" => "Here: a wooden one." } ]
    end
    search("banco", "Había un banco de madera junto al lago.")
    expect(SensePicker).to have_received(:pick_sense).with(hash_including(native_language: Language.find_by(code: "en")))
    expect(json[:response]).to include(short_gloss: { disambiguator: "(sentido de prueba)", translation: "test gloss for banco" },
                                       frequency_level: 4, understood_by: "almost_all", lemma: "banco")
    expect(json[:response][:meaning][:target_language_version])
      .to include(base_meaning: "una banca larga", base_connection: "los cambistas trabajaban en una", contextual_meaning: "Aquí: de madera, junto al lago.",
                  example_sentences: [ { sentence: "Oración de ejemplo.", translation: "Example sentence." } ])
    expect(json[:response][:meaning][:native_language_version]).to include(contextual_meaning: "Here: a wooden one.")
    expect(sense.sense_examples.order(:id).last.contextual_meaning).to eq("Aquí: de madera, junto al lago.")
  end

  it "si la oración no agrega nada, la respuesta reusada va sin nota" do
    search("banco", "Me senté en el banco del parque.")
    picker_chooses(1)
    search("banco", "Había un banco de madera junto al lago.")
    expect(response).to have_http_status(:ok)
    expect(json[:response][:meaning][:target_language_version][:contextual_meaning]).to be_nil
    expect(Sense.last.sense_examples.order(:id).last.contextual_meaning).to be_nil
  end

  it "si el selector la encuentra, se reusa sin llamar a la IA y suma el ejemplo" do
    search("banco", "Me senté en el banco del parque.")
    picker_chooses(1)
    expect(AiDictionary).not_to receive(:lookup)

    search("banco", "Los viejitos estaban en un banco de la plaza.")

    expect(response).to have_http_status(:ok)
    expect(CapturedTerm.count).to eq(1)
    term = CapturedTerm.last
    expect(term.ai_responses.count).to eq(2)
    expect(term.ai_responses.last.meta).to include("reused_sense" => true, "picker_model" => "test-picker")
    expect(Sense.count).to eq(1)
    expect(Sense.last.sense_examples_count).to eq(2)
    expect(json[:sense][:examples].map { |e| e[:sentence] }).to eq([ "Me senté en el banco del parque." ])
    expect(json[:sense][:rejectable]).to be(true)
    expect(json[:captured_term][:times_seen]).to eq(2)
    # lo que explicaba la oración original no viaja a la nueva
    expect(json[:response][:meaning][:native_language_version][:contextual_meaning]).to be_nil
  end

  it "si el selector dice que ninguna, la IA crea otra acepción y otra entrada (banco asiento / banco dinero)" do
    search("banco", "Me senté en el banco del parque.")
    picker_chooses(0)
    expect(AiDictionary).to receive(:lookup).once.and_call_original

    search("banco", "Fui al banco a sacar dinero.")

    expect(Sense.count).to eq(2)
    expect(CapturedTerm.count).to eq(2)
    expect(CapturedTerm.pluck(:sense_id).uniq.size).to eq(2)
  end

  it "le pasa al selector solo las acepciones de esa palabra, como palabra completa" do
    search("banco", "Me senté en el banco del parque.")
    data = AiDictionary.test_data("onda").merge("analyzed_unit" => "qué onda", "lemma" => "qué onda")
    allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(data, { "model" => "test-model" }))
    search("onda", "¿Qué onda, wey?")
    create(:sense, language: user_language.language, text: "ondas")

    candidates = Sense.candidates_for("Onda", language: user_language.language, context: "¿Qué onda, wey?")
    expect(candidates.map(&:lemma_text)).to eq([ "qué onda" ])
  end

  it "sin oración no hay acepción ni selector: se reusa la entrada por texto, como antes" do
    expect(SensePicker).not_to receive(:call_api)
    search("banco", "")
    search("banco", "")

    expect(Sense.count).to eq(0)
    expect(CapturedTerm.count).to eq(1)
  end

  it "una búsqueda ¿cómo digo? no crea acepciones" do
    search("to miss someone", "I miss you so much.", mode_hint: "expression")
    expect(Sense.count).to eq(0)
  end

  it "los ejemplos de otros se ven solo si vienen de una página pública" do
    search("banco", "Me senté en el banco del parque.")
    picker_chooses(1)
    search("banco", "Mi diario: hoy me senté en un banco.", as: other_user("diario@example.com"))
    search("banco", "El banco de madera estaba mojado.", as: other_user("web@example.com"), context_url: "https://www.elpais.com/nota")

    search("banco", "Otro banco más en la plaza.")
    sentences = json[:sense][:examples].map { |e| e[:sentence] }
    expect(sentences).to include("Me senté en el banco del parque.", "El banco de madera estaba mojado.")
    expect(sentences).not_to include("Mi diario: hoy me senté en un banco.")
  end

  it "las palabras cortas encuentran su acepción aunque haya muchas locuciones más populares que las contienen" do
    lang = user_language.language
    60.times { |i| create(:sense, language: lang, text: "a la palabra#{i}", sense_examples_count: 5) }
    la = create(:sense, language: lang, text: "la")
    create(:sense, language: lang, text: "a.m.")

    context = "a la #{(0...60).map { |i| "palabra#{i}" }.join(' ')}"
    candidates = Sense.candidates_for("la", language: lang, context: context)
    expect(candidates.first).to eq(la)
    expect(candidates.size).to eq(Sense::MAX_CANDIDATES)
    expect(Sense.candidates_for("a.m.", language: lang).map(&:lemma_text)).to eq([ "a.m" ]) # sin el punto final, como todo término
  end

  it "si el selector falla, la llamada completa no duplica la acepción" do
    search("banco", "Me senté en el banco del parque.")
    allow(SensePicker).to receive(:pick_sense).and_return([ nil, { "picker_error" => "timeout" } ])

    search("banco", "Fui al banco a sacar dinero.")
    expect(Sense.count).to eq(1)
    # sin respuesta del selector no se sabe la acepción: va a la entrada "significado desconocido"
    expect(CapturedTerm.order(:created_at).pluck(:sense_id)).to eq([ Sense.last.id, nil ])
  end

  describe "una entrada por acepción, sin cruces" do
    it "una búsqueda con oración no adopta la entrada sin acepción (ni su respuesta)" do
      search("banco", "")
      unknown = CapturedTerm.last
      search("banco", "Me senté en el banco del parque.")

      expect(CapturedTerm.count).to eq(2)
      expect(unknown.reload.sense_id).to be_nil
      expect(unknown.ai_responses.count).to eq(1)
      seat = CapturedTerm.find_by(sense: Sense.last)
      expect(seat.ai_responses.count).to eq(1)
    end

    it "una búsqueda sin oración no cae en la entrada de una acepción" do
      search("banco", "Me senté en el banco del parque.")
      search("banco", "")

      expect(CapturedTerm.count).to eq(2)
      expect(CapturedTerm.find_by(sense_id: nil).ai_responses.count).to eq(1)
      expect(CapturedTerm.find_by(sense: Sense.last).ai_responses.count).to eq(1)
    end
  end

  it "una oración ya resuelta por el selector se recicla a otra persona, y se puede rechazar" do
    search("banco", "Me senté en el banco del parque.")
    picker_chooses(1)
    search("banco", "Fui al banco a sacar dinero.") # el selector se equivoca

    other = other_user("otra@example.com")
    expect(SensePicker).to receive(:pick_sense).never
    search("banco", "Fui al banco a sacar dinero.", as: other)
    expect(CapturedTerm.last.ai_responses.last.meta).to include("recycled_from", "reused_sense" => true)
    expect(json[:sense][:rejectable]).to be(true) # el error se puede corregir igual que con el selector
  end

  describe "URL de los ejemplos" do
    it "solo guarda el origen http(s) público: ni javascript:, ni rutas, ni sitios privados" do
      expect(Sense.public_origin("javascript://example.com/%0aalert(1)")).to be_nil
      expect(Sense.public_origin("https://www.ElPais.com/nota?token=secreto")).to eq("https://www.elpais.com")
      expect(Sense.public_origin("https://mail.google.com/mail/u/0/#inbox")).to be_nil
      expect(Sense.public_origin("https://web.whatsapp.com/")).to be_nil
      expect(Sense.public_origin("no es url")).to be_nil
    end

    it "de un sitio privado o de red interna no queda ni el dominio" do
      %w[https://account.amazon.jobs/es https://mail.yahoo.com/d https://calendar.google.com/x https://codeshare.io/ab
         https://www.mycoco.us/lista http://192.168.1.4/a http://servidor/a https://chatgpt.com/c/1].each do |url|
        expect(Sense.public_origin(url)).to be_nil, url
      end
      %w[https://medium.com https://happy.com https://www.google.com https://applesfera.com].each do |url|
        expect(Sense.public_origin("#{url}/a|b?b=1#c")).to eq(url)
      end
    end

    it "una extensión vieja manda la dirección completa: en ninguna tabla queda más que el dominio" do
      search("banco", "Me senté en el banco del parque.", context_url: "https://elpais.com/nota?token=secreto")

      expect(CapturedTerm.last.context_url).to eq("https://elpais.com")
      expect(AiResponse.last.meta["context_url"]).to eq("https://elpais.com")
      expect(SenseExample.last.context_url).to eq("https://elpais.com")
    end

    it "desde un sitio privado no queda nada, y los modelos recortan aunque no pase por la API" do
      search("banco", "Me senté en el banco del parque.", context_url: "https://mail.google.com/mail/u/0/#inbox/abc")
      expect(CapturedTerm.last.context_url).to be_nil
      expect(AiResponse.last.meta).not_to have_key("context_url")

      CapturedTerm.last.update!(context_url: "https://elpais.com/nota?a=1")
      AiResponse.last.update!(meta: AiResponse.last.meta.merge("context_url" => "https://elpais.com/nota?a=1"))
      expect(CapturedTerm.last.context_url).to eq("https://elpais.com")
      expect(AiResponse.last.meta["context_url"]).to eq("https://elpais.com")
    end

    it "la limpieza de lo ya guardado: dominio, o nada si es privado" do
      require Rails.root.join("db/migrate/20261224191950_keep_only_page_origin")
      search("banco", "Me senté en el banco del parque.", context_url: "https://elpais.com/nota")
      term, response, example = CapturedTerm.last, AiResponse.last, SenseExample.last
      full = "https://elpais.com/it's?token=secreto"
      term.update_columns(context_url: full)
      response.update_columns(meta: response.meta.merge("context_url" => full))
      ActiveRecord::Migration.suppress_messages { KeepOnlyPageOrigin.new.up }
      expect([ term.reload.context_url, response.reload.meta["context_url"], example.reload.context_url ]).to all(eq("https://elpais.com"))
      expect(response.meta["context_sentence"]).to eq("Me senté en el banco del parque.")

      full = "https://chatgpt.com/c/123"
      term.update_columns(context_url: full)
      response.update_columns(meta: response.meta.merge("context_url" => full))
      ActiveRecord::Migration.suppress_messages { KeepOnlyPageOrigin.new.up }
      expect(term.reload.context_url).to be_nil
      expect(response.reload.meta).not_to have_key("context_url")
    end

    it "lo capturado en un sitio privado no se le muestra a otros" do
      search("banco", "Me senté en el banco del parque.")
      picker_chooses(1)
      search("banco", "Te veo en el banco de siempre.", as: other_user("gmail@example.com"),
                                                        context_url: "https://mail.google.com/mail/u/0/#inbox/abc")
      search("banco", "Otro banco más en la plaza.")

      expect(json[:sense][:examples].map { |e| e[:sentence] }).not_to include("Te veo en el banco de siempre.")
    end

    it "la vista no pinta un href javascript: aunque esté en la base" do
      search("banco", "Me senté en el banco del parque.")
      Sense.last.sense_examples.update_all(context_url: "javascript://example.com/%0aalert(1)", user_id: user.id)
      picker_chooses(1)
      post "/entrar", params: { email: user.email, password: "12345678" }
      post "/buscar", params: { word: "banco", context: "Otra oración con banco.", mode: "meaning" }
      follow_redirect!
      expect(response.body).to include("Me senté en el banco del parque.")
      expect(response.body).not_to include("javascript:")
    end
  end

  describe "¿No es este sentido?" do
    before do
      search("banco", "Me senté en el banco del parque.")
      picker_chooses(1)
    end

    it "API: vuelve a buscar con la llamada completa y borra la búsqueda equivocada" do
      search("banco", "Fui al banco a sacar dinero.", as: other_user("otra@example.com"))
      wrong_term = CapturedTerm.last
      expect(Sense.last.sense_examples_count).to eq(2)

      expect(AiDictionary).to receive(:lookup).once.and_call_original
      post "/api/v1/captured_terms/#{wrong_term.id}/other_sense",
           headers: { "Authorization" => "Bearer #{ApiToken.issue(wrong_term.user)}" }

      expect(response).to have_http_status(:ok)
      expect(Sense.count).to eq(2)
      expect(Sense.first.reload.sense_examples_count).to eq(1) # la oración equivocada ya no es su ejemplo
      expect(CapturedTerm.exists?(wrong_term.id)).to be(false) # solo existía por el error
      new_term = CapturedTerm.find(json[:captured_term][:id])
      expect(new_term.sense).to eq(Sense.last)
      expect(Sense.last.sense_examples.pluck(:sentence)).to eq([ "Fui al banco a sacar dinero." ])
      expect(json[:sense][:rejectable]).to be(false)
    end

    # Revisión de Michael a coco#90: buscar A, luego B, luego A otra vez vuelve a la fila de A, que no es
    # la última. Rechazar desde A rechaza A (no B), y la búsqueda nueva conserva el contenido de A.
    it "rechaza la respuesta que se ve, no la última, y conserva su contenido" do
      song = create(:content, user: user, language: user_language.language, body: "Fui al banco a sacar dinero.")
      search("banco", "Fui al banco a sacar dinero.")
      term = CapturedTerm.last
      viewed = term.ai_responses.max_by(&:created_at)
      viewed.update!(content: song)
      search("banco", "Ya cerró el banco.")
      later = term.ai_responses.reload.max_by(&:created_at)
      expect(later).not_to eq(viewed)

      post "/api/v1/captured_terms/#{term.id}/other_sense", params: { response_id: viewed.id }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(AiResponse.exists?(viewed.id)).to be(false)
      expect(AiResponse.exists?(later.id)).to be(true) # la otra búsqueda sigue ahí
      fresh = AiResponse.find(json[:response_id])
      expect(fresh.meta["context_sentence"]).to eq("Fui al banco a sacar dinero.")
      expect(fresh.content).to eq(song)

      # una respuesta de otra entrada: nada que rechazar
      post "/api/v1/captured_terms/#{term.id}/other_sense", params: { response_id: fresh.id }, headers: headers
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "web: desde una búsqueda, la búsqueda nueva lleva el contenido de esa búsqueda (o ninguno)" do
      song = create(:content, user: user, language: user_language.language, body: "Fui al banco a sacar dinero.")
      post "/entrar", params: { email: user.email, password: "12345678" }
      post "/buscar", params: { word: "banco", context: "Fui al banco a sacar dinero.", mode: "meaning", contenido: song.id }
      term = CapturedTerm.last
      viewed = term.ai_responses.max_by(&:created_at)
      expect(response).to redirect_to(term_path(term, buscado: "banco", de_una: 1, respuesta: viewed.id, contenido: song.id))
      follow_redirect!
      button = Nokogiri::HTML(response.body).at_css("form:has(button.aidict-btn-other-sense)")
      expect(button.at_css("input[name=contenido]")["value"]).to eq(song.id.to_s)

      # con la frase: después de corregir, "atrás" sigue volviendo a esa oración del texto
      get term_path(term, buscado: "banco", de_una: 1, respuesta: viewed.id, contenido: song.id, frase: 2)
      button = Nokogiri::HTML(response.body).at_css("form:has(button.aidict-btn-other-sense)")
      expect(button.at_css("input[name=frase]")["value"]).to eq("2")
      patch "/terminos/#{term.id}/otro-sentido", params: { respuesta: viewed.id, contenido: song.id, frase: 2 }
      fresh = AiResponse.order(:created_at).last
      expect(fresh.content).to eq(song)
      expect(response).to redirect_to(term_path(fresh.captured_term, buscado: "banco", de_una: 1, respuesta: fresh.id, contenido: song.id, frase: 2))
      follow_redirect!
      expect(Nokogiri::HTML(response.body).at_css("a.aidict-btn-back")["href"]).to eq("/consumir/#{song.id}#frase-2")
    end

    it "si la entrada estaba en tu lista, la nueva hereda la lista; con preguntas de seguimiento no se borra" do
      search("banco", "Fui al banco a sacar dinero.")
      term = CapturedTerm.last
      expect(term.ai_responses.count).to eq(2) # la del parque + la reusada
      first_response = term.ai_responses.order(:created_at).first
      first_response.destroy! # que la entrada solo exista por la búsqueda reusada
      term.add_to_list!
      term.ai_responses.create!(question: "¿Y en plural?", response_json: {}, meta: {})

      post "/api/v1/captured_terms/#{term.id}/other_sense", headers: headers

      expect(response).to have_http_status(:ok)
      expect(CapturedTerm.find(json[:captured_term][:id])).to be_state_on_list
      expect(CapturedTerm.exists?(term.id)).to be(true) # tiene una pregunta de seguimiento
    end

    it "la búsqueda nueva conserva las pistas de la original" do
      search("banco", "Fui al banco a sacar dinero.", known_language_hint: "target")
      expect(AiDictionary).to receive(:lookup).with(hash_including(known_language_hint: "target")).and_call_original

      post "/api/v1/captured_terms/#{CapturedTerm.last.id}/other_sense", headers: headers
      expect(response).to have_http_status(:ok)
    end

    it "la llamada completa no sabe qué rechazaste: es una segunda opinión sin sesgo" do
      search("banco", "Fui al banco a sacar dinero.")
      expect(AiDictionary).to receive(:lookup).with(hash_excluding(:rejected_sense)).and_call_original

      post "/api/v1/captured_terms/#{CapturedTerm.last.id}/other_sense", headers: headers
      expect(response).to have_http_status(:ok)
    end

    it "si vuelve con la misma acepción, se queda la original con sus etiquetas, sin duplicado, y se avisa" do
      search("banco", "Fui al banco a sacar dinero.")
      term = CapturedTerm.last
      original = term.sense
      original.update!(data: original.data.merge("understood_by" => "few", "frequency_level" => 8))
      expect(SensePicker).to receive(:same_sense?).with(an_instance_of(Sense), original, sentence: "Fui al banco a sacar dinero.").and_return(true)

      expect { post "/api/v1/captured_terms/#{term.id}/other_sense", headers: headers }.not_to change(Sense, :count)

      expect(json[:captured_term][:id]).to eq(term.id)
      expect(json[:response]).to include(understood_by: "few", frequency_level: 8) # no las de la llamada nueva (almost_all, 4)
      expect(json[:sense]).to include(only_sense: true, rejectable: false)
      expect(term.ai_responses.reload.max_by(&:created_at).meta).to include("rejected_sense_id" => original.id, "only_sense" => true)

      post "/entrar", params: { email: user.email, password: "12345678" }
      get "/terminos/#{term.id}", params: { buscado: "banco", respuesta: term.ai_responses.max_by(&:created_at).id }
      expect(response.body).to include("We found no other meaning of this word that fits this sentence.")
    end

    it "API: 422 si la respuesta no salió de reusar una acepción" do
      post "/api/v1/captured_terms/#{CapturedTerm.first.id}/other_sense", headers: headers
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "web: el término muestra los ejemplos y el botón, y el botón busca otro sentido" do
      post "/entrar", params: { email: user.email, password: "12345678" }
      post "/buscar", params: { word: "banco", context: "Fui al banco a sacar dinero.", mode: "meaning" }
      term = CapturedTerm.last
      follow_redirect!
      expect(response.body).to include("Other real examples", "Me senté en el banco del parque.", "Not this meaning?")

      # el botón lleva la respuesta que se ve (revisión de Michael a coco#90: A → B → A)
      button = Nokogiri::HTML(response.body).at_css("form.button_to:has(.aidict-btn-other-sense), form:has(button.aidict-btn-other-sense)")
      expect(button.at_css("input[name=respuesta]")["value"]).to eq(term.ai_responses.max_by(&:created_at).id.to_s)
      patch "/terminos/#{term.id}/otro-sentido", params: { respuesta: button.at_css("input[name=respuesta]")["value"], contenido: "" }
      new_term = CapturedTerm.last
      expect(new_term.sense).not_to eq(term.sense)
      expect(response).to redirect_to(term_path(new_term, buscado: "banco", de_una: 1, respuesta: new_term.ai_responses.sole.id))
      # la entrada tenía otra búsqueda válida (la del parque): se queda, sin la equivocada
      expect(term.reload.ai_responses.count).to eq(1)
    end
  end
end
