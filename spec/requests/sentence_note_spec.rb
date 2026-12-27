require "rails_helper"

# «En esta oración»: a veces la IA escribe la nota en un solo idioma ("terso", 26/12/2026). El bloque
# entero, título incluido, solo se ve donde hay nota (lv-*: frame.css esconde la del otro idioma).
RSpec.describe "La nota «En esta oración»", type: :request do
  let!(:es) { create(:language, :español) }
  let!(:en) { create(:language, :inglés) }
  let(:user) { create(:user) }

  before do
    user.user_languages.create!(native: true, language: en)
    user.user_languages.create!(active: true, native: false, language: es)
    post "/entrar", params: { email: user.email, password: "12345678" }
  end

  # las clases del bloque de la nota, o nil si no hay bloque
  def note_classes(target:, native:)
    answer = AiDictionary.test_data("tersa")
    answer["meaning"]["target_language_version"]["contextual_meaning"] = target
    answer["meaning"]["native_language_version"]["contextual_meaning"] = native
    allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(answer, {}))
    post "/buscar", params: { word: "tersa", context: "Su piel es tersa", mode: "meaning" }
    follow_redirect!
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).at_css(".aidict-contextual")&.[](:class)&.split
  end

  it "en los dos idiomas, se ve siempre" do
    expect(note_classes(target: "nota", native: "note")).to eq(%w[aidict-contextual])
  end

  it "solo en tu idioma, el título se esconde con ella en la vista del idioma que aprendes" do
    expect(note_classes(target: nil, native: "note")).to eq(%w[aidict-contextual lv-native])
  end

  it "solo en el idioma que aprendes, se esconde en la vista del tuyo" do
    expect(note_classes(target: "nota", native: nil)).to eq(%w[aidict-contextual lv-target])
  end

  it "sin nota, no hay título" do
    expect(note_classes(target: nil, native: "")).to be_nil
  end
end
