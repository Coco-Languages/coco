require "rails_helper"
require Rails.root.join("script/regression/budget")

RSpec.describe Budget do
  it "cuenta lo que va en camino: con cuatro a la vez nunca se pasa, aunque todas cuesten lo peor" do
    budget = described_class.new(1.0)
    calls = Concurrent::AtomicFixnum.new
    Array.new(4) do
      Thread.new do
        while budget.reserve(0.15)
          calls.increment
          sleep 0.002
          budget.settle(0.15, 0.15)
        end
      end
    end.each(&:join)

    expect(calls.value).to eq(6)
    expect(budget.spent).to be_within(1e-6).of(0.9)
  end

  it "si no cabe, espera a las que van en camino, y sigue si costaron menos" do
    budget = described_class.new(0.2)
    budget.reserve(0.15)
    waiting = Thread.new { budget.reserve(0.15) }
    sleep 0.01 until waiting.status == "sleep"
    budget.settle(0.15, 0.01)

    expect(waiting.value).to be(true)
  end

  it "sin nada en camino y sin lugar, no" do
    budget = described_class.new(0.1)
    expect(budget.reserve(0.15)).to be(false)
  end

  it "sin tope deja pasar todo" do
    expect(described_class.new(nil).reserve(1000)).to be(true)
  end

  it "una llamada que la API rechazó no cuesta; una que no contestó cuenta como lo peor" do
    expect(described_class.failed_cost("Anthropic API error 429: {}", 0.15)).to eq(0.0)
    expect(described_class.failed_cost("El AI Dictionary no respondió (Net::ReadTimeout, 2 intentos)", 0.15)).to eq(0.15)
  end
end
