require "rails_helper"

# El inicio ligero: la búsqueda y las 3 puertas (Entender, Comunicarte, Repasar).
RSpec.describe "Inicio", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user, fluency_level: 4) }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  it "muestra la búsqueda y las 3 puertas; Repasar cuenta las cartas de hoy" do
    get "/"
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#search-page form input#word")).to be_present
    expect(page.css(".home-door .cc-panel-title").map(&:text)).to eq(%w[Understand Communicate Review])
    expect(response.body).to include("No cards yet.")

    role.flashcards.create!(card_type: "definition", front: "de madrugada", back: "b")
    get "/"
    expect(response.body).to include("1 card left for today.")
    expect(Nokogiri::HTML(response.body).at_css(%(.home-door[href="/estudiar"] [role="progressbar"]))).to be_present
  end

  it "sin palabra en la URL no pone el cursor en la búsqueda (no abre el teclado); con ?word= sí" do
    get "/"
    expect(Nokogiri::HTML(response.body).at_css("input#word[autofocus]")).to be_nil
    get "/", params: { word: "llevar" }
    expect(Nokogiri::HTML(response.body).at_css("input#word[autofocus]")).to be_present
  end
end
