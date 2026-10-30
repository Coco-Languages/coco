require "rails_helper"

# Casos límite de Lemma.possible_for con formas reales: una muestra de la lista de michmech
# (spec/fixtures/lemmas/es-sample.txt: quedar, dar, decir, ir, sentar, poner, ver, traer, pedir,
# acordar, echar, tomar, vestir, levantar, ser, y vale/vete/tomate). Un bug que aparezca en uso
# real con un pronombre pegado o una abreviatura entra aquí como una fila más.
RSpec.describe Lemma do
  let(:es) { create(:language, :español) }

  before { LemmaList.import!(es, Rails.root.join("spec/fixtures/lemmas/es-sample.txt").read) }

  def candidates(word, context: nil)
    described_class.possible_for(word, language: es, context: context).pluck(:key)
  end

  describe "pronombres pegados al verbo" do
    {
      # imperativo de tú, con y sin la tilde (en chats se escribe sin ella)
      "quédate" => "quedar", "quedate" => "quedar", "dámelo" => "dar", "damelo" => "dar", "dime" => "decir",
      "díselo" => "decir", "ponte" => "poner", "tráemelo" => "traer", "pídele" => "pedir", "levántate" => "levantar",
      "acuérdate" => "acordar", "échale" => "echar", "tómatelo" => "tomar", "vístete" => "vestir",
      # infinitivo y gerundio
      "decírselo" => "decir", "verla" => "ver", "dármelo" => "dar", "diciéndome" => "decir", "yéndose" => "ir",
      "trayéndolo" => "traer", "pidiéndole" => "pedir", "vistiéndose" => "vestir", "siéndolo" => "ser",
      # nosotros + nos pierde la s ("vamos" + "nos"); vosotros + os pierde la d ("sentad" + "os")
      "vámonos" => "ir", "sentémonos" => "sentar", "quedémonos" => "quedar", "levantémonos" => "levantar",
      "sentaos" => "sentar", "levantaos" => "levantar"
    }.each do |word, verb|
      it("#{word} → #{verb}") { expect(candidates(word)).to include(verb) }
    end

    # Una forma que ya está en la lista nunca se parte (si no, "vale" traería "ir" por va + le).
    # El costo: "vete" (irse) y "tómate" sin tilde caen en su homógrafo y los resuelve la llamada completa.
    it "no parte una forma conocida" do
      expect(candidates("vale")).to eq([ "valer" ])
      expect(candidates("vete")).to eq([ "vetar" ])
      expect(candidates("tomate")).not_to include("tomar")
    end

    it "no inventa: lo que no termina en pronombre, o cuya raíz no es forma de nada, no trae nada" do
      expect(candidates("paola")).to be_empty
      expect(candidates("xyzte")).to be_empty
    end

    it "solo en idiomas que pegan pronombres" do
      expect(described_class.without_clitics("quédate", create(:language, :inglés))).to eq([])
    end
  end

  describe "locuciones" do
    let!(:echar_de_menos) { described_class.for!(es, "echar de menos") }
    let!(:darse_cuenta) { described_class.for!(es, "darse cuenta") }
    let!(:que_onda) { described_class.for!(es, "qué onda") }

    it "la trae solo si sus otras palabras están en la oración" do
      expect(candidates("echo", context: "Te echo de menos.")).to include("echar de menos")
      expect(candidates("echo", context: "Echo sal a la sopa.")).not_to include("echar de menos")
      expect(candidates("de", context: "La casa de mi madre.")).not_to include("echar de menos")
    end

    it "con el verbo conjugado, pronominal o con pronombres pegados" do
      expect(candidates("di", context: "Me di cuenta tarde.")).to include("darse cuenta")
      expect(candidates("dándome", context: "Estaba dándome cuenta.")).to include("darse cuenta")
      expect(candidates("cuenta", context: "Date cuenta de lo que hiciste.")).to include("darse cuenta")
    end

    it "con abreviaturas de chat y sin tildes" do
      expect(candidates("onda", context: "q onda wey")).to include("qué onda")
      expect(candidates("onda", context: "que onda")).to include("qué onda")
      expect(candidates("menos", context: "te echo d menos")).to include("echar de menos")
    end
  end
end
