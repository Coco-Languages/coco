require 'rails_helper'

RSpec.describe CaptureVerdict do
  def verdict(**args)
    described_class.for(**{ transparency: 'opaque', times_seen: 1 }.merge(args)).verdict
  end

  def kind(**args)
    described_class.for(**{ transparency: 'opaque', fluency_level: 4 }.merge(args)).kind
  end

  it 'banda igual o más básica que tu nivel: hueco en el mapa, al mazo ya' do
    expect(verdict(frequency_level: 2, fluency_level: 4)).to eq('deck_now')
    expect(verdict(frequency_level: 4, fluency_level: 4)).to eq('deck_now')
  end

  it 'una banda por encima de tu nivel: tu siguiente nivel, al mazo ya' do
    expect(verdict(frequency_level: 5, fluency_level: 4)).to eq('deck_now')
  end

  it 'dos o más bandas por encima: todavía no, a la lista' do
    expect(verdict(frequency_level: 6, fluency_level: 4)).to eq('later')
    expect(verdict(frequency_level: 7, fluency_level: 4)).to eq('later')
  end

  it 'dice cuál de los dos casos de "al mazo ya" es' do
    expect(kind(frequency_level: 4)).to eq('gap')
    expect(kind(frequency_level: 5)).to eq('next_level')
    expect(kind(frequency_level: 6)).to be_nil
    expect(described_class.for(frequency_level: 5, transparency: 'opaque', fluency_level: 4).as_json)
      .to include(kind: 'next_level')
  end

  it 'capturarla más de una vez la acerca una banda' do
    expect(verdict(frequency_level: 6, fluency_level: 4, times_seen: 2)).to eq('deck_now')
    expect(verdict(frequency_level: 7, fluency_level: 4, times_seen: 2)).to eq('later')
  end

  it 'un cognado transparente no merece carta, sea cual sea la banda' do
    expect(verdict(frequency_level: 1, fluency_level: 4, transparency: 'obvious')).to eq('no_card')
  end

  it 'sin nivel del usuario no decide, pero lo dice' do
    result = described_class.for(frequency_level: 3, transparency: 'opaque', fluency_level: nil)
    expect(result.verdict).to be_nil
    expect(result.reason).to match(/Fija tu nivel/)
  end

  it 'sin banda (nombre propio, otro idioma) no decide' do
    expect(verdict(frequency_level: nil, fluency_level: 4)).to be_nil
  end
end
