# SM-2 → FSRS (lib/fsrs.rb). Añade la memoria de FSRS a cada carta (state, stability,
# difficulty) y la calcula reproduciendo su historial de repasos, como hace Anki al activar
# FSRS. No mueve ninguna fecha: las cartas siguen tocando cuando tocaban; FSRS decide desde
# el próximo repaso.
#
# Las notas pasan de la escala SM-2 (0, 2, 4, 5) a la de FSRS (1 Mal, 2 Regular, 3 Bien, 4 Fácil).
class SwitchFlashcardsToFsrs < ActiveRecord::Migration[8.1]
  class Card < ActiveRecord::Base
    self.table_name = "flashcards"
  end

  class Repetition < ActiveRecord::Base
    self.table_name = "flashcard_repetitions"
  end

  STATES = { learning: 1, review: 2, relearning: 3 }.freeze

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

    Repetition.where.not(quality: nil).find_each { |r| r.update_columns(quality: Fsrs::SM2_TO_RATING.fetch(r.quality)) }

    Card.find_each do |card|
      reps = Repetition.where(flashcard_id: card.id).where.not(quality: nil).order(:created_at)
      fsrs = Fsrs.replay(reps.map { |r| [ r.quality, r.created_at ] })
      card.update_columns(state: STATES.fetch(fsrs.state), step: fsrs.step, stability: fsrs.stability,
                          difficulty: fsrs.difficulty, last_action_quality: reps.last&.quality)
    end
  end

  # Las notas ya se reescribieron a la escala FSRS: no hay vuelta automática.
  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
