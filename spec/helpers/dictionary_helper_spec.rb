require "rails_helper"

RSpec.describe DictionaryHelper, type: :helper do
  it "dice cuántos nativos entienden la acepción: 'casi todos' solo si no es común" do
    expect(helper.understood_by_label("almost_all", "raro")).to eq("lo entienden casi todos los nativos")
    expect(helper.understood_by_label("few", "poco común")).to eq("pocos nativos lo entienden")
    expect(helper.understood_by_label("almost_all", "común")).to be_nil
    expect(helper.understood_by_label("few", "común")).to eq("pocos nativos lo entienden") # "cachai": común en Chile
    expect(helper.understood_by_label(nil, "raro")).to be_nil
  end
end
