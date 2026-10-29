require "rails_helper"

RSpec.describe DictionaryHelper, type: :helper do
  it "dice cuántos nativos entienden la acepción: 'casi todos' solo si no es común" do
    expect(helper.understood_by_label("almost_all", "raro")).to eq("lo entienden casi todos los nativos")
    expect(helper.understood_by_label("few", "poco común")).to eq("pocos nativos lo entienden")
    expect(helper.understood_by_label("almost_all", "común")).to be_nil
    expect(helper.understood_by_label("few", "común")).to eq("pocos nativos lo entienden") # "cachai": común en Chile
    expect(helper.understood_by_label(nil, "raro")).to be_nil
    # regional: en la región lo entienden todos; la etiqueta habla de fuera de ella
    expect(helper.understood_by_label("many", "común", region: "México")).to eq("fuera de México, no todos lo entienden")
    expect(helper.understood_by_label("almost_all", "raro", region: "México")).to eq("lo entienden casi todos los nativos")
    expect(helper.understood_by_label("few", "raro", region: "México")).to eq("fuera de México, casi nadie lo entiende")
    # sin commonality (la cabeza que llega primero) "casi todos" espera a la página
    expect(helper.understood_by_label("almost_all", nil)).to be_nil
  end
end
