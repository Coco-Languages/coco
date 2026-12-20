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
    # Entender pone el cursor en la búsqueda; su enlace lleva a Leer
    expect(page.at_css(%(.home-door[data-action*="home#focusSearch"] a.home-door-link[href="/leer"]))).to be_present
    expect(response.body).to include("No cards yet.")

    role.flashcards.create!(card_type: "definition", front: "de madrugada", back: "b")
    get "/"
    expect(response.body).to include("1 card left for today.")
    expect(Nokogiri::HTML(response.body).at_css(%(.home-door[href="/estudiar"] [role="progressbar"]))).to be_present
  end

  it "Repasar distingue un mazo vacío, un mazo que espera a mañana y un día terminado" do
    get "/"
    expect(response.body).to include("No cards yet.")

    card = role.flashcards.create!(card_type: "definition", front: "mañana", back: "b")
    card.update!(next_action_date: Fsrs.day_start + 3.days) # todo el mazo es para otro día
    get "/"
    expect(response.body).to include("No cards due today.").and(satisfy { |b| !b.include?("No cards yet.") })

    card.update!(last_action_date: Time.current, next_action_date: Fsrs.day_start + 2.days) # la estudiaste hoy
    get "/"
    expect(CGI.unescapeHTML(response.body)).to include("You're done for today.")
  end

  it "la búsqueda empieza compacta y llega abierta con ?word= (el Atajo de iOS)" do
    get "/"
    expect(Nokogiri::HTML(response.body).at_css(".home-search")["data-home-expanded-value"]).to eq("false")
    get "/", params: { word: "llevar", context: "Me llevé el libro." }
    search = Nokogiri::HTML(response.body).at_css(".home-search")
    expect(search["data-home-expanded-value"]).to eq("true")
    expect(search.at_css("textarea#context").text).to include("Me llevé el libro.")
  end

  it "si la IA falla después de la cabeza, vuelve un solo inicio (un fondo, un buscador)" do
    allow_any_instance_of(CaptureSearch).to receive(:call) do |_, &block|
      block.call(AiDictionary.test_data("llevar"))
      raise AiDictionary::Error, "boom"
    end
    post "/buscar/vivo", params: { word: "llevar" }
    _head, reopen = response.body.split("</turbo-stream>")
    fragment = Nokogiri::HTML(reopen[/<template>(.*)<\/template>/m, 1])
    expect(reopen).to include('action="replace"', 'target="search-page"')
    expect(fragment.css(".home").size).to eq(1)
    expect(fragment.css("#search-page").size).to eq(1)
    expect(fragment.css("form input#word").size).to eq(1)
  end

  it "sin palabra en la URL no pone el cursor en la búsqueda (no abre el teclado); con ?word= sí" do
    get "/"
    expect(Nokogiri::HTML(response.body).at_css("input#word[autofocus]")).to be_nil
    get "/", params: { word: "llevar" }
    expect(Nokogiri::HTML(response.body).at_css("input#word[autofocus]")).to be_present
  end
end
