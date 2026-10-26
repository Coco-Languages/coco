# Una fila por repaso de una Flashcard: el log que alimenta el SRS.
class FlashcardRepetition < ApplicationRecord
  belongs_to :flashcard
end
