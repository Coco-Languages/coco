# Cuántas pistas viste en cada repaso (CardHints): una pista quita botones (easy; con una
# oración, también good), y el ajuste de FSRS a tus repasos podrá saber cuáles tuvieron ayuda.
class AddHintsUsedToFlashcardRepetitions < ActiveRecord::Migration[8.1]
  def change
    add_column :flashcard_repetitions, :hints_used, :integer, default: 0, null: false,
               comment: "Cuántas pistas (CardHints) abriste antes de calificar, 0 = ninguna. Con alguna no hay easy; si una era oración, solo wrong o hard"
  end
end
