require "rails_helper"

# Mi lista con el diseño de Paco (MiLista, 20/12/2026): dos secciones por el veredicto, la píldora de
# frecuencia sin rango de palabras y su explicación en una hoja.
RSpec.describe "Mi lista", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user, fluency_level: 3) }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  def page = Nokogiri::HTML(response.body)

  def listed(text, band)
    role.captured_terms.create!(term: text, frequency_level: band, state: :on_list).tap do |term|
      term.ai_responses.create!(question: nil, meta: {}, response_json: { "short_gloss" => { "translation" => "to #{text}" } })
    end
  end

  it "sin palabras, el estado vacío lleva a buscar" do
    get "/lista"
    expect(page.at_css(".cc-empty-title").text).to eq("No saved words yet")
    expect(page.at_css(".cc-empty a[href='/?focus=1']").text).to eq("Look up a word")
  end

  it "con tu nivel, separa lo que vale ahora de lo demás; la frecuencia dice solo la palabra y se explica al tocarla" do
    listed("casa", 2)    # hueco en tu mapa
    listed("rodilla", 4) # tu siguiente nivel
    listed("cubil", 9)   # para después
    get "/lista"

    expect(page.at_css(".mylist-count").text).to eq("3 saved words")
    now, rest = page.css(".mylist-section")
    expect(now.at_css(".cc-overline").text).to eq("Most important now")
    expect(now.css(".cc-wrow-term").map(&:text)).to eq(%w[casa rodilla])
    expect(now.css(".cc-chip-green").map(&:text)).to eq(["Gap in your map", "Next level (+1)"])
    expect(rest.at_css(".cc-overline").text).to eq("Everything else")
    expect(rest.css(".cc-wrow-term").map(&:text)).to eq(%w[cubil])
    expect(rest.at_css(".cc-chip-orange").text).to eq("Better for later")

    pill = rest.at_css("button.cc-wrow-freq")
    expect(pill.text.strip).to eq(I18n.t("dictionary.levels.level_9.label", locale: :en))
    expect(pill.text).not_to match(/\d/) # sin "10.000–20.000"
    expect(pill["data-freqsheet-explain-param"]).to eq(I18n.t("dictionary.levels.level_9.explain", locale: :en))
    expect(page.at_css("dialog.mylist-sheet .cc-sheet-actions button").text).to eq("Got it")
    expect(rest.at_css("a.cc-wrow-hit")["href"]).to eq("/terminos/#{CapturedTerm.find_by(term: "cubil").id}")
  end

  it "sin nivel, las cinco primeras arriba y el resto abajo, como antes" do
    role.update!(fluency_level: nil)
    7.times { |i| listed("palabra#{i}", i + 1) }
    get "/lista"
    now, rest = page.css(".mylist-section")
    expect(now.css(".cc-wrow").size).to eq(5)
    expect(rest.css(".cc-wrow").size).to eq(2)
    expect(page.css(".cc-wrow-tags .cc-chip-green, .cc-wrow-tags .cc-chip-orange")).to be_empty
  end
end
