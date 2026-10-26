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
    allow(SensePicker).to receive(:pick) do |candidates:, **|
      [ choice.positive? ? candidates[choice - 1] : nil, { "picker_choice" => choice, "picker_model" => "test-picker" } ]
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
    expect(sense.unit).to eq("banco")
    expect(sense.language).to eq(user_language.language)
    expect(sense.sense_examples.pluck(:sentence)).to eq([ "Me senté en el banco del parque." ])
    expect(CapturedTerm.last.sense).to eq(sense)
    expect(CapturedTerm.last.ai_responses.last.meta["sense_id"]).to eq(sense.id)
    expect(json[:sense][:id]).to eq(sense.id)
    expect(json[:sense][:examples]).to eq([]) # la oración que estás viendo no se repite
    expect(json[:sense][:rejectable]).to be(false)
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
    data = AiDictionary.test_data("onda").merge("analyzed_unit" => "qué onda")
    allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(data, { "model" => "test-model" }))
    search("onda", "¿Qué onda, wey?")
    Sense.create!(language: user_language.language, native_language: Language.find_by(code: "en"), unit: "ondas", unit_key: "ondas")

    candidates = Sense.candidates_for("Onda", language: user_language.language, native_language: Language.find_by(code: "en"))
    expect(candidates.map(&:unit)).to eq([ "qué onda" ])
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

    it "API: 422 si la respuesta no salió de reusar una acepción" do
      post "/api/v1/captured_terms/#{CapturedTerm.first.id}/other_sense", headers: headers
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "web: el término muestra los ejemplos y el botón, y el botón busca otro sentido" do
      post "/entrar", params: { email: user.email, password: "12345678" }
      post "/buscar", params: { word: "banco", context: "Fui al banco a sacar dinero.", mode: "meaning" }
      term = CapturedTerm.last
      follow_redirect!
      expect(response.body).to include("Otros ejemplos reales", "Me senté en el banco del parque.", "¿No es este sentido?")

      patch "/terminos/#{term.id}/otro-sentido"
      new_term = CapturedTerm.last
      expect(new_term.sense).not_to eq(term.sense)
      expect(response).to redirect_to(term_path(new_term, buscado: "banco"))
      # la entrada tenía otra búsqueda válida (la del parque): se queda, sin la equivocada
      expect(term.reload.ai_responses.count).to eq(1)
    end
  end
end
