require "rails_helper"

# Las formas se ligan a su lema y las acepciones cuelgan del lema
# (coco-hq/docs/diccionario-por-acepciones.md › "ligar las formas a su palabra base").
RSpec.describe "Lemas", type: :request do
  let(:user_language) { create(:user_language, :student) }
  let!(:user) { user_language.user }
  let(:headers) { valid_headers }
  let(:lang) { user_language.language }
  let!(:english) { create(:language, :inglés) }

  before { user.user_languages.create!(native: true, language: english) }

  def search(word, context, as: headers)
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: word, context_sentence: context }, headers: as
  end

  # la IA completa contesta con este lema (y unidad, si se amplió)
  def ai_says(lemma, analyzed_unit: nil)
    allow(AiDictionary).to receive(:lookup) do |word_or_phrase:, **|
      data = AiDictionary.test_data(word_or_phrase).merge("lemma" => lemma, "analyzed_unit" => analyzed_unit)
      AiDictionary::Result.new(data, { "model" => "test-model" })
    end
  end

  def picker_chooses(choice)
    allow(SensePicker).to receive(:pick_sense) do |candidates:, **|
      [ choice.positive? ? candidates[choice - 1] : nil,
        { "picker_choice" => choice, "picker_candidates" => candidates.map(&:id) } ]
    end
  end

  def other_user(email, native:)
    other = create(:user, email: email)
    other.user_languages.create!(active: true, native: false, language: lang)
    other.user_languages.create!(native: true, language: native)
    { "Authorization" => "Bearer #{ApiToken.issue(other)}" }
  end

  it "la entrada es el lema con la forma vista, y el par forma → lema se aprende" do
    ai_says("correr")
    search("corriste", "¿Corriste ayer en el parque?")

    term = CapturedTerm.last
    expect([ term.term, term.form ]).to eq([ "correr", "corriste" ])
    expect(json[:captured_term]).to include(term: "correr", form: "corriste")
    expect(Sense.last.lemma_text).to eq("correr")
    expect(Inflection.find_by(form: "corriste")).to have_attributes(source: "ai", lemma: Lemma.find_by(key: "correr"))
  end

  it "si lo buscado ya es el lema, no hay forma entre paréntesis" do
    ai_says("correr")
    search("Correr", "Me gusta correr.")
    expect(CapturedTerm.last.form).to be_nil
    expect(Inflection.count).to eq(0)
  end

  it "una forma conocida encuentra las acepciones de su lema sin llamar a la IA completa" do
    ai_says("correr")
    search("corriste", "¿Corriste ayer en el parque?")
    picker_chooses(1)
    expect(AiDictionary).not_to receive(:lookup)

    search("corriste", "Corriste muy rápido.")
    expect(CapturedTerm.count).to eq(1)
    expect(Sense.count).to eq(1)
    expect(json[:sense][:rejectable]).to be(true)
  end

  it "la acepción reusada trae la traducción de la forma del selector, y se recicla con la oración" do
    ai_says("correr")
    search("corriste", "¿Corriste ayer en el parque?")
    allow(SensePicker).to receive(:pick_sense) do |candidates:, **|
      [ candidates.first, { "picker_choice" => 1, "picker_candidates" => candidates.map(&:id) },
        { "target" => nil, "native" => nil, "form" => "you ran" } ]
    end

    search("corriste", "Corriste muy rápido.")
    expect(json[:response][:form_translation]).to eq("you ran")
    expect(json[:response][:meaning][:target_language_version][:contextual_meaning]).to be_nil

    # otra persona, misma oración y mismo nativo: se recicla con la traducción
    search("corriste", "Corriste muy rápido.", as: other_user("otra@example.com", native: english))
    expect(CapturedTerm.last.ai_responses.last.meta).to include("recycled_from")
    expect(json[:response][:form_translation]).to eq("you ran")
  end

  it "una forma nueva de un lema con acepciones: el selector las ve después de la llamada completa y no duplica" do
    ai_says("correr")
    search("corriste", "¿Corriste ayer en el parque?")
    picker_chooses(1)

    search("corrió", "El perro corrió detrás de la pelota.") # "corrió" todavía no está ligada a correr

    expect(AiDictionary).to have_received(:lookup).twice
    expect(Sense.count).to eq(1)
    expect(CapturedTerm.count).to eq(1)
    response = CapturedTerm.last.ai_responses.order(:created_at).last
    expect(response.meta).to include("late_picker_choice" => 1, "sense_id" => Sense.last.id)
    expect(response.meta).not_to have_key("reused_sense") # hubo llamada completa: no cuenta como reuso
    expect(response.meta).to include("existing_sense" => true)
    expect(Sense.last.sense_examples_count).to eq(2)
    expect(Inflection.where(form: "corrió").count).to eq(1)
  end

  it "si el selector tardío dice que es otro sentido, nace otra acepción del mismo lema y otra entrada" do
    ai_says("correr")
    search("corriste", "¿Corriste ayer en el parque?")
    picker_chooses(0)

    search("corrió", "Se corrió la voz.")
    expect(Sense.where(lemma: Lemma.find_by(key: "correr")).count).to eq(2)
    expect(CapturedTerm.count).to eq(2)
  end

  it "una forma con varios lemas ofrece las acepciones de todos (fui → ir, ser), más la forma como lema" do
    ir = create(:sense, language: lang, text: "ir")
    ser = create(:sense, language: lang, text: "ser")
    fui = create(:sense, language: lang, text: "fui")
    irse = create(:sense, language: lang, text: "irse") # el pronominal: "me fui"
    create(:sense, language: lang, text: "iris")
    Inflection.create!(language: lang, form: "fui", lemma: ir.lemma, source: "list")
    Inflection.create!(language: lang, form: "fui", lemma: ser.lemma, source: "list")

    expect(Sense.candidates_for("Fui", language: lang)).to contain_exactly(ir, ser, fui, irse)
  end

  it "las locuciones que contienen el lema también son candidatas (echo → echar → echar de menos)" do
    echar = create(:sense, language: lang, text: "echar")
    locution = create(:sense, language: lang, text: "echar de menos")
    Inflection.create!(language: lang, form: "echo", lemma: echar.lemma, source: "list")

    expect(Sense.candidates_for("echo", language: lang, context: "Te echo de menos.")).to eq([ echar, locution ]) # primero el lema, después la locución
  end

  it "una locución es candidata solo si sus otras palabras (o sus formas) están en la oración" do
    de = create(:sense, language: lang, text: "de")
    echar = create(:sense, language: lang, text: "echar de menos")
    darse = create(:sense, language: lang, text: "darse cuenta")
    Inflection.create!(language: lang, form: "echo", lemma: Lemma.for!(lang, "echar"), source: "list")
    Inflection.create!(language: lang, form: "di", lemma: Lemma.for!(lang, "dar"), source: "list")

    expect(Sense.candidates_for("de", language: lang, context: "La casa de mi madre.")).to eq([ de ])
    expect(Sense.candidates_for("de", language: lang, context: "Te echo de menos.")).to eq([ de, echar ])
    expect(Sense.candidates_for("cuenta", language: lang, context: "Me di cuenta tarde.")).to eq([ darse ])
    expect(Sense.candidates_for("cuenta", language: lang, context: "Abrí una cuenta.")).to eq([])
    # desde el verbo, aunque "darse" no sea lema propio (diste → dar → darse cuenta)
    Inflection.create!(language: lang, form: "diste", lemma: Lemma.for!(lang, "dar"), source: "list")
    expect(Sense.candidates_for("diste", language: lang, context: "No te diste cuenta.")).to eq([ darse ])
  end

  it "un verbo pronominal que dijo la IA se encuentra desde las formas de la lista (acuerdo → acordar → acordarse)" do
    acordarse = create(:sense, language: lang, text: "acordarse")
    irse = create(:sense, language: lang, text: "irse")
    Inflection.create!(language: lang, form: "acuerdo", lemma: Lemma.for!(lang, "acordar"), source: "list")
    Inflection.create!(language: lang, form: "voy", lemma: Lemma.for!(lang, "ir"), source: "list")

    expect(Sense.candidates_for("acuerdo", language: lang, context: "No me acuerdo.")).to eq([ acordarse ])
    expect(Sense.candidates_for("voy", language: lang, context: "Ya me voy.")).to eq([ irse ])
  end

  it "el filtro de locuciones no mira acentos ni pronombres pegados al verbo" do
    que_onda = create(:sense, language: lang, text: "qué onda")
    pelo = create(:sense, language: lang, text: "tomarle el pelo")
    pasarla = create(:sense, language: lang, text: "pasársela bien")
    Inflection.create!(language: lang, form: "tomó", lemma: Lemma.for!(lang, "tomar"), source: "list")
    Inflection.create!(language: lang, form: "pasé", lemma: Lemma.for!(lang, "pasar"), source: "list")

    expect(Sense.candidates_for("onda", language: lang, context: "que onda wey")).to eq([ que_onda ])
    expect(Sense.candidates_for("pelo", language: lang, context: "Me tomó el pelo.")).to eq([ pelo ])
    expect(Sense.candidates_for("bien", language: lang, context: "Me la pasé bien.")).to eq([ pasarla ])

    souvenir = create(:sense, language: lang, text: "se souvenir")
    Inflection.create!(language: lang, form: "souviens", lemma: Lemma.for!(lang, "souvenir"), source: "list")
    expect(Sense.candidates_for("souviens", language: lang, context: "Je me souviens.")).to eq([ souvenir ])
  end

  it "un verbo con pronombres pegados llega a su lema (quédate → quedar, quedarse; dámelo → dar)" do
    es = create(:language, :español)
    quedar = create(:sense, language: es, text: "quedar")
    quedarse = create(:sense, language: es, text: "quedarse")
    dar = create(:sense, language: es, text: "dar")
    ir = create(:sense, language: es, text: "ir")
    Inflection.create!(language: es, form: "queda", lemma: quedar.lemma, source: "list")
    Inflection.create!(language: es, form: "da", lemma: dar.lemma, source: "list")
    Inflection.create!(language: es, form: "va", lemma: ir.lemma, source: "list")
    Inflection.create!(language: es, form: "vale", lemma: Lemma.for!(es, "valer"), source: "list")

    expect(Sense.candidates_for("Quédate", language: es)).to contain_exactly(quedar, quedarse)
    expect(Sense.candidates_for("quedate", language: es)).to contain_exactly(quedar, quedarse)
    expect(Sense.candidates_for("dámelo", language: es)).to eq([ dar ])
    # una forma conocida no se parte: "vale" es de valer, no "va" + "le"
    expect(Sense.candidates_for("vale", language: es)).to eq([])
  end

  it "en italiano también: la consonante doblada y el infinitivo sin -e (dammelo → dare, dirtelo → dire)" do
    it = create(:language, :italiano)
    dare = create(:sense, language: it, text: "dare")
    dire = create(:sense, language: it, text: "dire")
    Inflection.create!(language: it, form: "da", lemma: dare.lemma, source: "list")

    expect(Sense.candidates_for("dammelo", language: it)).to eq([ dare ])
    expect(Sense.candidates_for("dirtelo", language: it)).to eq([ dire ])
    # solo con el idioma de la búsqueda: en inglés no se parte nada
    expect(Sense.candidates_for("dammelo", language: create(:language, :inglés))).to eq([])
  end

  it "las abreviaturas de chat cuentan para las locuciones (q onda, echo d menos)" do
    es = create(:language, :español)
    que_onda = create(:sense, language: es, text: "qué onda")
    menos = create(:sense, language: es, text: "echar de menos")
    Inflection.create!(language: es, form: "echo", lemma: Lemma.for!(es, "echar"), source: "list")

    expect(Sense.candidates_for("onda", language: es, context: "Q onda carnal")).to eq([ que_onda ])
    expect(Sense.candidates_for("echo", language: es, context: "echo d menos mi pais")).to eq([ menos ])
  end

  it "una oración entera no es una entrada de diccionario: sin lema ni acepción, la entrada es lo buscado" do
    ai_says(nil)
    search("me gusta la manera en la que hablas, ", "Me gusta la manera en la que hablas, de verdad.")

    expect([ Lemma.count, Sense.count, Inflection.count ]).to eq([ 0, 0, 0 ])
    expect(CapturedTerm.last.term).to eq("me gusta la manera en la que hablas")
  end

  describe "una acepción para todos los idiomas nativos" do
    let(:french) { create(:language, :francés) }

    it "otro nativo reusa la acepción: se traduce (sin la llamada completa) y la traducción queda para los demás" do
      search("banco", "Me senté en el banco del parque.")
      picker_chooses(1)

      expect(AiDictionary).not_to receive(:lookup)
      search("banco", "El banco estaba mojado.", as: other_user("fr1@example.com", native: french))
      expect(Sense.count).to eq(1)
      expect(Sense.last.translations.pluck(:native_language_id)).to contain_exactly(english.id, french.id)
      expect(json[:response][:short_gloss][:translation]).to start_with("[fr]")
      expect(json[:sense][:rejectable]).to be(true)
      expect(CapturedTerm.last.ai_responses.last.meta).to include("translator_model" => "test")

      expect(SenseTranslator).not_to receive(:translate)
      search("banco", "Un banco de madera.", as: other_user("fr2@example.com", native: french))
      expect(json[:response][:short_gloss][:translation]).to start_with("[fr]")
      expect(Sense.last.sense_examples_count).to eq(3)
    end

    it "si la traducción falla, la llamada completa contesta sin quedar como la traducción" do
      search("banco", "Me senté en el banco del parque.")
      picker_chooses(1)
      allow(SenseTranslator).to receive(:translate).and_raise("overloaded")

      expect(AiDictionary).to receive(:lookup).once.and_call_original
      search("banco", "El banco estaba mojado.", as: other_user("fr1@example.com", native: french))
      expect(Sense.count).to eq(1)
      expect(Sense.last.translations.pluck(:native_language_id)).to eq([ english.id ])
    end

    it "si la traducción falla y la llamada completa analizó otro lema, no se guarda como traducción de la elegida" do
      search("onda", "Tiene buena onda.")
      picked = Sense.last
      picker_chooses(1)
      allow(SenseTranslator).to receive(:translate).and_raise("overloaded")
      ai_says("qué onda", analyzed_unit: "qué onda")

      search("onda", "¿Qué onda, wey?", as: other_user("fr1@example.com", native: french))
      expect(picked.translations.pluck(:native_language_id)).to eq([ english.id ])
      expect(CapturedTerm.last.term).to eq("qué onda")
    end

    it "el selector tardío elige una acepción de otro nativo: la acepción se traduce" do
      ai_says("correr")
      search("corriste", "¿Corriste ayer en el parque?")
      picker_chooses(1)

      search("corrió", "El perro corrió.", as: other_user("fr1@example.com", native: french))
      expect(Sense.count).to eq(1)
      expect(Sense.last.translations.pluck(:native_language_id)).to contain_exactly(english.id, french.id)
    end

    it "una traducción sin idioma nativo no se duplica y se queda con la duplicada al fusionar" do
      en_sense = create(:sense, language: lang, native: english)
      dup = create(:sense, language: lang)
      dup.translate!(nil, { "otra" => true }, of: dup.data)
      expect(dup.translations.where(native_language_id: nil).count).to eq(1)

      dup.merge_into!(en_sense)
      expect(en_sense.translations.pluck(:native_language_id)).to eq([ english.id ])
      expect(dup.translations.pluck(:native_language_id)).to eq([ nil ])
    end
  end

  # La historia completa de punta a punta: forma → lema → acepción → otro nativo la reusa traducida →
  # la rechaza → nace otra → la fusión (sabiendo del rechazo) → una búsqueda reciclada cae en la que quedó.
  it "historia: correr entre dos nativos, con rechazo, fusión y reciclaje" do
    french = create(:language, :francés)
    ai_says("correr")
    search("corriste", "¿Corriste ayer en el parque?")
    correr = Sense.last
    expect(CapturedTerm.last).to have_attributes(term: "correr", form: "corriste", sense_id: correr.id)

    # B (nativo francés) busca otra forma: la lista ya la liga a correr, el selector la elige y se traduce
    Inflection.create!(language: lang, form: "corro", lemma: correr.lemma, source: "list")
    picker_chooses(1)
    b = other_user("b@example.com", native: french)
    search("corro", "Corro cada mañana.", as: b)
    b_term = CapturedTerm.find(json[:captured_term][:id])
    expect(b_term).to have_attributes(term: "correr", form: "corro", sense_id: correr.id)
    expect(json[:response][:short_gloss][:translation]).to start_with("[fr]")
    expect(correr.translations.pluck(:native_language_id)).to contain_exactly(english.id, french.id)

    # B dice "¿No es este sentido?": la llamada completa crea otra acepción y la fusión sabe del rechazo
    post "/api/v1/captured_terms/#{b_term.id}/other_sense", headers: b
    nueva = Sense.last
    expect(nueva).not_to eq(correr)
    expect(SenseDedupeJob).to have_been_enqueued.with(nueva.id, correr.id, "Corro cada mañana.")

    # el modelo de fusión decide que B se equivocó: vuelve a la acepción de siempre, sin duplicado
    allow(SensePicker).to receive(:find_duplicate).and_return(1)
    SenseDedupeJob.perform_now(nueva.id, correr.id, "Corro cada mañana.")
    expect(nueva.reload.merged_into).to eq(correr)
    expect(CapturedTerm.where(user: b_term.user).pluck(:sense_id)).to eq([ correr.id ])

    # C (también francés) repite la búsqueda de B: se recicla la respuesta, y cae en la acepción que quedó
    expect(AiDictionary).not_to receive(:lookup)
    search("corro", "Corro cada mañana.", as: other_user("c@example.com", native: french))
    expect(CapturedTerm.last).to have_attributes(term: "correr", sense_id: correr.id)
    expect(CapturedTerm.last.ai_responses.last.meta).to include("recycled_from")
  end

  describe "reciclaje por oración: la acepción, no la respuesta" do
    let(:french) { create(:language, :francés) }

    # la llamada completa explica esta oración en particular (sentido secundario)
    def ai_says_in_context
      allow(AiDictionary).to receive(:lookup) do |word_or_phrase:, **|
        data = AiDictionary.test_data(word_or_phrase)
        data["meaning"]["target_language_version"]["contextual_meaning"] = "aquí: en sentido figurado"
        data["meaning"]["native_language_version"]["contextual_meaning"] = "here: figuratively"
        AiDictionary::Result.new(data, { "model" => "test-model" })
      end
    end

    it "otro nativo con la misma palabra y oración: misma acepción, traducida, sin selector ni llamada completa" do
      ai_says_in_context
      search("banco", "Me senté en el banco del parque.")
      sense = Sense.last

      expect(SensePicker).not_to receive(:pick_sense)
      expect(AiDictionary).to receive(:lookup).never
      search("banco", "Me senté en el banco del parque.", as: other_user("fr1@example.com", native: french))
      expect(CapturedTerm.last.sense).to eq(sense)
      expect(json[:response][:short_gloss][:translation]).to start_with("[fr]")
      meaning = json[:response][:meaning]
      expect(meaning[:target_language_version][:contextual_meaning]).to eq("aquí: en sentido figurado")
      expect(meaning[:native_language_version][:contextual_meaning]).to be_nil # era de otro idioma
      expect(json[:sense][:rejectable]).to be(true)
    end

    it "con tu mismo nativo, aunque cambie el modelo, conserva también la explicación en contexto en tu idioma" do
      ai_says_in_context
      search("banco", "Me senté en el banco del parque.")

      allow(AiDictionary).to receive(:model).and_return("otro-modelo")
      expect(AiDictionary).to receive(:lookup).never
      search("banco", "Me senté en el banco del parque.", as: other_user("en1@example.com", native: english))
      expect(json[:response][:meaning][:native_language_version][:contextual_meaning]).to eq("here: figuratively")
    end
  end

  describe "web" do
    before { post "/entrar", params: { email: user.email, password: "12345678" } }

    it "la lista y la entrada dicen 'correr (corriste)'" do
      ai_says("correr")
      post "/buscar", params: { word: "corriste", context: "¿Corriste ayer?", mode: "meaning" }
      follow_redirect!
      expect(response.body).to include("correr</span><span class=\"aidict-term-form\">(corriste)</span>")

      CapturedTerm.last.add_to_list!
      get "/lista"
      expect(response.body).to include("correr <span class=\"mylist-form\">(corriste)</span>")
    end
  end

  describe "si se seleccionan varias palabras" do
    let(:en) { english }

    def sense(text, forms: [], language: en)
      lemma = Lemma.for!(language, text)
      forms.each { |form| Inflection.create!(language: language, lemma: lemma, form: form, source: "list") }
      Sense.create!(language: language, lemma: lemma, data: {})
    end

    def candidates(word, context, language: en)
      Sense.candidates_for(word, language: language, context: context)
    end

    it "encuentra la expresión y la palabra por sus formas, aunque la selección entera no sea una" do
      jot_down = sense("jot down")
      Inflection.create!(language: en, lemma: Lemma.for!(en, "jot"), form: "jotted", source: "list")
      ask = sense("ask", forms: %w[asked])

      expect(candidates("jotted down", "She jotted down the number.")).to eq([ jot_down ])
      expect(candidates("were asked", "We were asked to leave.")).to eq([ ask ])
    end

    it "si una expresión cubre lo seleccionado, no ofrece las palabras sueltas ni otras expresiones" do
      sense("down")
      sense("get", forms: %w[got])
      sense("get up")
      get_down = sense("get down")

      expect(candidates("got down", "He got down when they got up.")).to eq([ get_down ])
    end

    it "una palabra repetida en la expresión cuenta una vez" do
      over = sense("over")
      budget = sense("budget")
      over_and_over = sense("over and over")

      # "over and over" solo cubre "over": no deja fuera a "over" ni a "budget"
      expect(candidates("over budget", "We went over budget and missed the deadline.")).to contain_exactly(over_and_over, over, budget)
    end

    it "sin una expresión que la cubra, primero las expresiones y después las palabras" do
      blame = sense("blame")
      take_the_blame = sense("take the blame")

      expect(candidates("blame you", "I blame you, but I take the blame.")).to eq([ take_the_blame, blame ])
    end

    it "separa los pronombres pegados de cada palabra" do
      es = create(:language, :español)
      quedar = sense("quedar", forms: %w[queda], language: es)
      expect(candidates("quédate aquí", "Quédate aquí conmigo.", language: es)).to eq([ quedar ])
    end

    it "un trozo largo de oración no trae las acepciones de cada palabra" do
      sense("dog")
      expect(candidates("the dog that I saw yesterday", "It is the dog that I saw yesterday.")).to be_empty
    end

    it "no hace más consultas por seleccionar más palabras" do
      count = lambda do |word|
        queries = 0
        counter = ->(*, payload) { queries += 1 unless payload[:name] == "SCHEMA" || payload[:cached] }
        ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { candidates(word, "One two three four five.") }
        queries
      end
      count.("one two") # las del esquema, fuera de la cuenta
      expect(count.("one two three four five")).to eq(count.("one two"))
    end

    it "sin oración, no recicla la respuesta de una de sus palabras" do
      ai_says("deber")
      search("deber", nil)
      ai_says("deber algo")
      search("deber algo", nil)

      expect(AiDictionary).to have_received(:lookup).twice
      expect(AiResponse.last.source).to eq("generated")
    end
  end
end
