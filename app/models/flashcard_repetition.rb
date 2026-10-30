# Una fila por repaso de una Flashcard: el log que alimenta el SRS.
class FlashcardRepetition < ApplicationRecord
  belongs_to :flashcard

  # El estado de la carta ANTES del repaso (el de Flashcard)
  enum :state, { learning: 1, review: 2, relearning: 3 }, prefix: :before
end
