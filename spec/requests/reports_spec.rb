require "rails_helper"

# "Algo raro" (Report): desde el término, la carta y la extensión; se lee en /admin/busquedas.
RSpec.describe "Reportes", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user) }
  let(:term) do
    role.captured_terms.create!(term: "correr", form: "corriste", context: "Corriste mucho.", state: :on_list).tap do |t|
      t.ai_responses.create!(question: nil, meta: { "searched_term" => "corriste", "context_sentence" => "Corriste mucho." },
                             response_json: { "short_gloss" => { "disambiguator" => "ir rápido", "translation" => "to run" } })
    end
  end

  before { user.user_languages.create!(native: true, language: create(:language, :inglés)) }

  def log_in
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  it "el término y la carta muestran el botón, y el reporte guarda lo que se vio" do
    log_in
    get "/terminos/#{term.id}"
    expect(response.body).to include('turbo-frame id="report"')

    post "/reportes", params: { term_id: term.id, note: "  no es este sentido " }
    expect(response.body).to include('turbo-frame id="report"')
    report = Report.last
    expect(report).to have_attributes(source: "term", note: "no es este sentido", captured_term: term,
                                      ai_response: term.ai_responses.first, flashcard: nil)
    expect(report.snapshot).to include("term" => "correr", "form" => "corriste", "gloss" => "to run", "searched_term" => "corriste")
  end

  it "desde el estudio guarda la carta tal como estaba" do
    log_in
    card = role.flashcards.create!(captured_term: term, card_type: :definition, front: "ir rápido", back: "correr",
                                   extra: { "hint" => "to run" })
    get "/estudiar"
    expect(response.body).to include('turbo-frame id="report"')

    post "/reportes", params: { card_id: card.id, note: "la pista no ayuda" }
    report = Report.last
    expect(report).to have_attributes(source: "card", note: "la pista no ayuda", flashcard: card, captured_term: term)
    expect(report.snapshot).to include("front" => "ir rápido", "back" => "correr", "extra" => { "hint" => "to run" })
  end

  it "sin decir qué está mal no se guarda: vuelve el formulario abierto, con lo que se reportaba" do
    log_in
    post "/reportes", params: { term_id: term.id, response_id: 7, note: "  " }
    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("turbo-frame#report details[open] textarea[required][data-trim-target=field]")).to be_present
    expect(page.at_css("[name=term_id]")["value"]).to eq(term.id.to_s)
    expect(page.at_css("[name=response_id]")["value"]).to eq("7")
    expect(Report.count).to eq(0)
  end

  it "no deja reportar lo de otro" do
    log_in
    other = create(:user).captured_terms.create!(term: "x", language: role.language)
    post "/reportes", params: { term_id: other.id, note: "x" }
    expect(response).to have_http_status(:not_found)
    expect(Report.count).to eq(0)
  end

  it "la extensión reporta por la API" do
    post "/api/v1/reports", params: { captured_term_id: term.id, note: "raro" }, headers: valid_headers, as: :json
    expect(response).to have_http_status(:ok)
    expect(Report.last).to have_attributes(source: "extension", note: "raro", captured_term: term)

    post "/api/v1/reports", params: { captured_term_id: 0 }, headers: valid_headers, as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "el admin ve los pendientes y los marca como revisados" do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("ADMIN_EMAILS").and_return("michael@example.com")
    log_in
    report = Report.capture!(user: user, source: "term", term: term, note: "sentido equivocado")
    get "/admin/busquedas"
    expect(response.body).to include("sentido equivocado", "Corriste mucho.")

    patch "/admin/reportes/#{report.id}/revisado"
    expect(report.reload.resolved_at).to be_present
    get "/admin/busquedas"
    expect(response.body).not_to include("sentido equivocado")
  end
end
