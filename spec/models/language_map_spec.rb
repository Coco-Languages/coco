require "rails_helper"

# «Tu mapa del idioma»: cien puntos por banda, vacíos hasta que haya datos reales (Michael, 21/12).
RSpec.describe LanguageMap do
  let(:user_language) { build(:user_language, fluency_level: nil) }
  let(:map) { described_class.new(user_language) }

  it "parte las bandas 1-9 según dictionary.levels, sin datos" do
    expect(map.bands.map(&:words)).to eq([ 100, 200, 300, 400, 1_000, 1_500, 1_500, 5_000, 10_000 ])
    expect(map.bands).to all(have_attributes(mastered: nil, reviewing: nil))
    expect(map.data?).to be(false)
    expect(map.band(3).dots).to eq([ :todo ] * 100)
  end

  it "siempre se abre en el nivel 1, sin atribuirte un nivel" do
    expect(map.default_level).to eq(1)
    user_language.fluency_level = 4
    expect(map.default_level).to eq(1)
  end

  it "con datos, pinta primero las dominadas y luego las de repaso, en orden" do
    band = described_class::Band.new(level: 3, words: 300, mastered: 30, reviewing: 61)
    expect(band.data?).to be(true)
    expect(band.dots.tally).to eq(mastered: 10, reviewing: 20, todo: 70)
    expect(band.dots.first(11)).to eq([ :mastered ] * 10 + [ :reviewing ])
  end

  it "una banda con todas sus palabras contadas no deja puntos vacíos falsos" do
    band = described_class::Band.new(level: 2, words: 200, mastered: 1, reviewing: 199)
    expect(band.dots).not_to include(:todo)
    expect(band.dots.size).to eq(100)
  end
end
