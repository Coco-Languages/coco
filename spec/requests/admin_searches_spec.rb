require "rails_helper"

# /admin/busquedas: solo para ADMIN_EMAILS.
RSpec.describe "Admin: búsquedas", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user) }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
    post "/buscar", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
  end

  def with_admins(emails)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("ADMIN_EMAILS").and_return(emails)
  end

  it "muestra las búsquedas con su camino a un admin" do
    with_admins("otra@example.com, Michael@example.com")
    get "/admin/busquedas"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("llevar", "Llevo dos horas esperando.", "michael@example.com")
    expect(response.body).to include("admin-search-path--")
  end

  it "muestra también las consultas sin entrada (para un amigo), en la lista y al tocarlas" do
    with_admins("michael@example.com")
    post "/compartir", params: { word: "banco", context: "Fui al banco.", language: "es", native: "en" }
    search = AiResponse.where(captured_term_id: nil).sole
    get "/admin/busquedas"
    expect(response.body).to include("Fui al banco.", "lookup only, no entry")
    get "/admin/busquedas/#{search.id}"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("banco", "Fui al banco.", "michael@example.com")
  end

  it "al tocar una búsqueda muestra la entrada como la vio su dueño" do
    with_admins("michael@example.com")
    search = AiResponse.where(question: nil).last
    get "/admin/busquedas"
    expect(response.body).to include("/admin/busquedas/#{search.id}")
    get "/admin/busquedas/#{search.id}"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("michael@example.com", "Llevo dos horas esperando.", "aidict-term")
    expect(response.body).to include(search.response_json.dig("short_gloss", "translation").to_s)
  end

  it "la vista de una búsqueda tampoco existe para quien no es admin" do
    with_admins("otra@example.com")
    get "/admin/busquedas/#{AiResponse.last.id}"
    expect(response).to have_http_status(:not_found)
  end

  it "lista las cuentas que todavía no tienen zona horaria" do
    with_admins("michael@example.com")
    create(:user, email: "paco@example.com", time_zone: "Europe/Madrid")
    get "/admin/busquedas"
    expect(response.body).to include("No time zone").or include("Sin zona horaria")
    expect(response.body).to include("michael@example.com")
    expect(response.body).not_to include("paco@example.com")
  end

  it "muestra las cifras de reúso arriba, y el link de admin al pie solo a un admin" do
    with_admins("michael@example.com")
    get "/admin/busquedas"
    expect(response.body).to include("admin-stats")
    expect(SearchStats.searches[:all]).to include(total: 1, full: 1, reused: 0, recycled: 0, users: 1)
    expect(SearchStats.searches(now: 8.days.from_now)[:week][:total]).to eq(0)

    get "/lista"
    expect(response.body).to include('href="/admin/busquedas"')
    with_admins("otra@example.com")
    get "/lista"
    expect(response.body).not_to include('href="/admin/busquedas"')
  end

  it "no existe para quien no es admin, ni sin ADMIN_EMAILS" do
    with_admins(nil)
    get "/admin/busquedas"
    expect(response).to have_http_status(:not_found)

    with_admins("otra@example.com")
    get "/admin/busquedas"
    expect(response).to have_http_status(:not_found)
  end

  it "pagina de a 50" do
    with_admins("michael@example.com")
    stub_const("Admin::SearchesController::PER_PAGE", 1)
    post "/buscar", params: { word: "correr", context: "Corro cada mañana.", mode: "meaning" }
    get "/admin/busquedas"
    expect(response.body).to include("?pagina=2")
    get "/admin/busquedas?pagina=2"
    expect(response.body).to include("?pagina=1").and include("Llevo dos horas")
  end
end
