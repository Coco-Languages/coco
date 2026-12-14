require "rails_helper"

RSpec.describe SearchInFlight do
  it "una búsqueda idéntica en curso: la segunda espera a que termine la primera" do
    order = Queue.new
    started = Queue.new
    first = Thread.new do
      described_class.run([ 1, "k" ]) do
        started << true
        sleep 0.2
        order << :first
      end
    end
    started.pop
    _, waited = described_class.run([ 1, "k" ]) { order << :second }
    first.join

    expect(waited).to be(true)
    expect([ order.pop, order.pop ]).to eq(%i[first second])
    expect(described_class.running?([ 1, "k" ])).to be(false)
  end

  it "otra llave (otro usuario u otra búsqueda) no espera" do
    started = Queue.new
    release = Queue.new
    first = Thread.new { described_class.run([ 1, "k" ]) { started << true; release.pop } }
    started.pop

    expect(described_class.run([ 2, "k" ]) { :ok }).to eq([ :ok, false ])
    expect(described_class.run([ 1, "otra" ]) { :ok }).to eq([ :ok, false ])
    release << true
    first.join
  end

  it "si la primera falla, la llave se libera y la segunda sigue por su cuenta" do
    expect { described_class.run([ 1, "k" ]) { raise "boom" } }.to raise_error("boom")
    expect(described_class.running?([ 1, "k" ])).to be(false)
    expect(described_class.run([ 1, "k" ]) { :ok }).to eq([ :ok, false ])
  end
end
