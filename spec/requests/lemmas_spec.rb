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
    allow(SensePicker).to receive(:pick) do |candidates:, **|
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
    expect(response.meta).not_to have_key("reused_sense") # la respuesta es completa: no hay nada que rechazar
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

    it "si la traducción falla, la llamada completa contesta y queda como la traducción" do
      search("banco", "Me senté en el banco del parque.")
      picker_chooses(1)
      allow(SenseTranslator).to receive(:translate).and_raise("overloaded")

      expect(AiDictionary).to receive(:lookup).once.and_call_original
      search("banco", "El banco estaba mojado.", as: other_user("fr1@example.com", native: french))
      expect(Sense.count).to eq(1)
      expect(Sense.last.translations.pluck(:native_language_id)).to contain_exactly(english.id, french.id)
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

    it "el selector tardío elige una acepción de otro nativo: la respuesta completa queda como su traducción" do
      ai_says("correr")
      search("corriste", "¿Corriste ayer en el parque?")
      picker_chooses(1)

      search("corrió", "El perro corrió.", as: other_user("fr1@example.com", native: french))
      expect(Sense.count).to eq(1)
      expect(Sense.last.translations.pluck(:native_language_id)).to contain_exactly(english.id, french.id)
    end

    it "una traducción sin idioma nativo no se duplica y pasa a la vieja al fusionar" do
      en_sense = create(:sense, language: lang, native: english)
      dup = create(:sense, language: lang)
      dup.translate!(nil, { "otra" => true })
      expect(dup.translations.where(native_language_id: nil).count).to eq(1)

      dup.merge_into!(en_sense)
      expect(en_sense.translations.pluck(:native_language_id)).to contain_exactly(english.id, nil)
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
      expect(response.body).to include("correr <span class=\"aidict-row-form\">(corriste)</span>")
    end
  end
end
