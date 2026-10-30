# SM-2 → FSRS (lib/fsrs.rb): la memoria de FSRS en cada carta (state, stability, difficulty) y
# las notas en la escala de FSRS. No convierte datos: no hay cartas viejas (Michael, 2026-10-30).
class SwitchFlashcardsToFsrs < ActiveRecord::Migration[8.1]
  def up
    add_column :flashcards, :state, :integer, default: 1, null: false,
               comment: "FSRS: 1 learning (nueva o aprendiendo), 2 review (graduada), 3 relearning (fallada, reaprendiendo)"
    add_column :flashcards, :stability, :float,
               comment: "FSRS: días hasta que la probabilidad de recordarla baja al 90%. nil = nunca estudiada"
    add_column :flashcards, :difficulty, :float, comment: "FSRS: 1 (fácil) a 10 (difícil). nil = nunca estudiada"
    change_column_comment :flashcards, :step,
                          "Paso de aprendizaje en learning/relearning (índice en Fsrs::LEARNING_STEPS o RELEARNING_STEPS); nil en review"
    change_column_comment :flashcards, :ease_factor, "Legado SM-2: sin uso desde FSRS (2026-10-30)"
    change_column_comment :flashcards, :last_action_quality, "La última nota FSRS: 1 Mal, 2 Regular, 3 Bien, 4 Fácil"
    change_column_comment :flashcard_repetitions, :quality, "La nota FSRS: 1 Mal, 2 Regular, 3 Bien, 4 Fácil"
    change_column_comment :flashcard_repetitions, :interval, "Días (float) que la carta llevaba agendada antes de este repaso"
    change_column_comment :flashcard_repetitions, :ease, "Legado SM-2: sin uso desde FSRS (2026-10-30)"
    change_column_comment :flashcard_repetitions, :days_late,
                          "Días de atraso respecto a la fecha prevista (solo repasos de cartas graduadas)"
  end

  def down
    remove_column :flashcards, :state
    remove_column :flashcards, :stability
    remove_column :flashcards, :difficulty
  end
end
