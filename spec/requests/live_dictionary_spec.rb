require "rails_helper"

# Las pantallas leen el diccionario de hoy, no la copia de lo que se mostró (AiResponse#answer;
# coco-hq/docs/definiciones-vivas.md). Lo de tu encuentro (oración, forma, nota) sigue saliendo de tu búsqueda.
RSpec.describe "Diccionario en vivo", type: :request do
  let!(:user) { create(:user, password: "secreto123") }
  let!(:user_language) { create(:user_language, :student, user: user) }
  let(:headers) { valid_headers }
  let!(:native) { user.user_languages.create!(native: true, language: create(:language, :inglés)).language }

  before { post "/entrar", params: { email: user.email, password: "secreto123" } }

  def search(word, sentence)
    answer = AiDictionary.test_response(word).data
    answer["form_translation"] = "form as seen"
    answer["meaning"].each_value { |version| version["contextual_meaning"] = "nota de #{word}" }
    allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(answer, {}))
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: word, context_sentence: sentence }, headers: headers
    AiResponse.find(json[:response_id])
  end

  def correct!(sense)
    data = sense.data.deep_dup
    data["short_gloss"]["disambiguator"] = "seña corregida"
    data["meaning"]["target_language_version"].merge!("primary_meaning" => "definición corregida",
                                                      "example_sentences" => [ { "sentence" => "Otro ejemplo corregido." } ])
    data.merge!("region" => "México", "register" => [ "slang" ])
    sense.rewrite!(data: data, translations: { sense.translations.sole.native_language_id =>
      { "gloss_translation" => "fixed gloss", "primary_meaning" => "fixed meaning", "example_translations" => [ "Another fixed example." ] } })
  end

  def queries
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" || payload[:cached] }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    expect(response).to have_http_status(:ok)
    count
  end

  describe "una acepción corregida" do
    let!(:response_row) { search("banco", "Me senté en el banco.") }
    let(:term) { response_row.captured_term }
    let(:page) { CGI.unescapeHTML(response.body) }

    it "se ve en la página de la palabra, también al repetir la búsqueda, con la nota de tu oración" do
      correct!(term.sense)
      get term_path(term, buscado: "banco", respuesta: response_row.id)
      expect(page).to include("seña corregida", "definición corregida", "fixed meaning", "México", "nota de banco")
      expect(page).not_to include("significado de prueba")

      search("banco", "Me senté en el banco.")
      expect(json[:response_id]).to eq(response_row.id)
      expect(json[:response][:meaning][:target_language_version][:primary_meaning]).to eq("definición corregida")
      expect(json[:captured_term][:short_gloss][:translation]).to eq("fixed gloss")
    end

    it "se ve en las cartas posibles, las pistas, la fuente y la región de la carta, y en un reporte" do
      card = user_language.flashcards.create!(captured_term: term, card_type: :definition, front: "seña vieja", back: "banco")
      correct!(term.sense)
      card.reload

      expect(FlashcardCandidates.for(term.reload).map { |candidate| candidate[:front] })
        .to eq([ "seña corregida", "fixed gloss", "Another fixed example." ])
      expect(CardHints.for(card).map { |hint| hint["text"] }).to start_with("definición corregida", "fixed gloss")
      expect(card.region).to eq("México")
      get source_card_path(card)
      expect(page).to include("definición corregida")
      get "/api/v1/flashcards/#{card.id}/source", headers: headers
      expect(json[:response][:short_gloss][:disambiguator]).to eq("seña corregida")
      expect(Report.capture!(user: user, source: "term", term: term, response_id: response_row.id).snapshot["gloss"]).to eq("fixed gloss")
    end

    it "no cambia la copia de lo que se mostró ese día ni el texto de tu carta" do
      card = user_language.flashcards.create!(captured_term: term, card_type: :definition, front: "seña vieja", back: "banco")
      expect { correct!(term.sense) }.not_to(change { [ response_row.reload.response_json, card.reload.front ] })
    end

    it "sin traducción a su nativo, la copia" do
      term.sense.translations.delete_all
      expect(response_row.reload.answer).to eq(response_row.response_json)
    end
  end

  it "sin acepción, la respuesta es la copia" do
    row = search("banco", nil)
    expect(row.meta["sense_id"]).to be_nil
    expect(row.answer).to eq(row.response_json)
  end

  describe "sin consultas por fila" do
    def add_words(words)
      words.each { |word| search(word, "Una oración con #{word}.").captured_term.add_to_list! }
    end

    it "la lista cuesta lo mismo con 2 palabras que con 8 (web y API)" do
      add_words(%w[uno dos])
      get terms_path # la primera vez carga el esquema
      web, api = [ -> { get terms_path }, -> { get "/api/v1/captured_terms", headers: headers } ].map { |visit| queries(&visit) }
      add_words(%w[tres cuatro cinco seis siete ocho])
      expect(CapturedTerm.state_on_list.where.not(sense_id: nil).count).to eq(8)
      expect(queries { get terms_path }).to eq(web)
      expect(queries { get "/api/v1/captured_terms", headers: headers }).to eq(api)
    end

    it "la cola de repaso cuesta lo mismo con 2 cartas que con 8 (web y API)" do
      add_cards = lambda do |words|
        words.each do |word|
          row = search(word, "Una oración con #{word}.")
          # una que sabe de qué búsqueda salió y otra que no
          [ row, nil ].each do |source|
            user_language.flashcards.create!(captured_term: row.captured_term, source_response: source, card_type: :definition, front: "seña de #{word}", back: word)
          end
        end
      end
      add_cards.(%w[uno dos])
      get study_path
      web, api = [ -> { get study_path }, -> { get "/api/v1/flashcards/due", headers: headers } ].map { |visit| queries(&visit) }
      add_cards.(%w[tres cuatro cinco seis siete ocho])
      expect(queries { get study_path }).to eq(web)
      expect(queries { get "/api/v1/flashcards/due", headers: headers }).to eq(api)
    end
  end

  describe "links compartidos" do
    def share
      post "/compartir", params: { word: "banco", context: "Me senté en el banco.", language: "es", native: "en" }
      SharedDefinition.order(:id).last
    end

    it "compartir otra vez da el mismo link; si la definición se corrigió, uno nuevo, y el de antes no cambia" do
      Language.find_by(code: "es") || create(:language, :español)
      first = share
      expect(share).to eq(first)

      correct!(first.sense)
      second = share
      expect(second).not_to eq(first)
      expect(second.response_json.dig("short_gloss", "translation")).to eq("fixed gloss")
      get shared_definition_path(first.token)
      expect(response.body).not_to include("fixed gloss")
    end
  end
end
