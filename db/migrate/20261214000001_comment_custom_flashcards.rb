# Carta propia (card_type custom): solo cambian los comentarios de las columnas.
class CommentCustomFlashcards < ActiveRecord::Migration[8.1]
  def change
    change_column_comment :flashcards, :card_type,
      from: "0 definition, 1 term_translation, 2 phrase_translation",
      to: "0 definition, 1 term_translation, 2 phrase_translation, 3 custom (carta propia: la escribe el estudiante, sin entrada)"
    change_column_comment :flashcards, :extra,
      from: "Pista opcional ('hint') en el idioma nativo",
      to: "Pista opcional ('hint'). En una carta propia también 'note' (la nota del dorso) y 'review' (la revisión de Coco: ok, reason, suggested, chosen tuya|coco, meta con modelo y segundos; nil si no se pidió)"
  end
end
