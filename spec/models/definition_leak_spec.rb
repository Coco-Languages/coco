require "rails_helper"

RSpec.describe DefinitionLeak do
  def leak(definition, *words, **options) = described_class.find(definition, words, **options)

  it "atrapa la palabra suelta o la forma, como palabra entera, sin mayúsculas" do
    expect(leak("Acción de Correr deprisa", "correr", "corriste")).to eq("correr")
    expect(leak("dijo que corriste", "correr", "corriste")).to eq("corriste")
    expect(leak("el corredor se mueve", "correr", "corriste")).to be_nil
  end

  it "no confunde una palabra con otra que empieza igual" do
    expect(leak("Hoja verde de la espinaca.", "espina")).to be_nil
    expect(leak("A rug on the floor: a carpet.", "car")).to be_nil
    expect(leak("Una planta con espina.", "espina")).to eq("espina")
  end

  it "atrapa 2+ palabras seguidas de una expresión, aunque cambie el verbo" do
    definition = "Sentir que algo malo va a pasar. Se usa con 'tener' o 'dar' ('me da mala espina')."
    expect(leak(definition, "tener mala espina")).to eq("mala espina")
    expect(leak("Tener mala espina: sentir desconfianza.", "tener mala espina")).to eq("tener mala espina")
    expect(leak("Notar algo; va seguido de «cuenta de».", "darse cuenta de")).to eq("cuenta de")
  end

  it "deja pasar las definiciones buenas de una expresión" do
    expect(leak("Sentir, sin pruebas claras, que algo malo va a pasar o que alguien no es de fiar.", "tener mala espina")).to be_nil
    expect(leak("Tener la sensación de que algo va a salir mal.", "tener mala espina")).to be_nil
    expect(leak("Una mala sensación sobre algo.", "tener mala espina")).to be_nil
    expect(leak("Sentir la falta de alguien o algo que se desea tener cerca.", "echar de menos")).to be_nil
    expect(leak("To leave the ground and begin flying.", "take off")).to be_nil
  end

  it "no marca una palabra aislada de una expresión (eso lo evita el prompt)" do
    expect(leak("Dedicar tiempo a algo que no vale la pena.", "perder el tiempo")).to be_nil
    expect(leak("Dejar de pensar algo y adoptar otra opinión.", "cambiar de opinión")).to be_nil
  end

  it "no marca un trozo de 2 palabras cortas («de la», «a la»)" do
    expect(leak("Al mismo tiempo, a la par.", "a la vez")).to be_nil
  end

  it "marca siempre la expresión entera, aunque todas sus palabras sean cortas" do
    expect(leak("Hacer algo a la vez que otra cosa.", "a la vez")).to eq("a la vez")
    expect(leak("To get up from bed.", "get up")).to eq("get up")
    expect(leak("To dig in and keep going.", "dig in")).to eq("dig in")
  end

  it "respeta los acentos" do
    expect(leak("Responder que sí con la cabeza.", "si")).to be_nil
    expect(leak("Dijo que él vendría.", "el tiempo")).to be_nil
  end

  it "sin palabras sueltas en la versión nativa (una palabra igual en el otro idioma no delata)" do
    expect(leak("A bread pan.", "pan", single_words: false)).to be_nil
    expect(leak("To sense trouble ('me da mala espina').", "tener mala espina", single_words: false)).to eq("mala espina")
  end
end
