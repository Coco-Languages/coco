require "rails_helper"

# El dorso no repite tu oración cuando es lo mismo que pedía el frente (Michael, 2026-12-28:
# «I applied for unemployment benefits» salía dos veces en una carta de «¿cómo digo?»)
RSpec.describe Flashcard, "#quote" do
  def card(front, context) = Flashcard.new(front: front, back: "Solicité el subsidio de desempleo.", context: context)

  it "se calla si la oración es el frente, sin importar mayúsculas, espacios ni signos en los extremos" do
    expect(card("I applied for unemployment benefits", "I applied for unemployment benefits").quote).to be_nil
    expect(card("I applied for unemployment benefits", "  i applied for  unemployment benefits. ").quote).to be_nil
  end

  it "enseña la oración cuando dice otra cosa que el frente" do
    expect(card("file a claim", "I need to file a claim").quote).to eq("I need to file a claim")
  end

  it "sin oración, nada" do
    expect(card("file a claim", nil).quote).to be_nil
  end
end
