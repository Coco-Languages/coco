# El log de cada repaso guarda qué planificador decidió y con qué memoria. Sirve para medir la
# retención real, comparar lo predicho con lo que pasó, y cambiar de versión de FSRS o de
# parámetros sabiendo qué produjo cada intervalo.
class AddSchedulerLogToFlashcardRepetitions < ActiveRecord::Migration[8.1]
  def change
    add_column :flashcard_repetitions, :scheduler, :string,
               comment: "Qué planificador agendó este repaso, con versión y parámetros (Fsrs::SCHEDULER, p. ej. 'fsrs-6.3.2-default')"
    add_column :flashcard_repetitions, :state, :integer,
               comment: "Estado FSRS de la carta ANTES del repaso: 1 learning, 2 review, 3 relearning. Retención real = aciertos (quality > 1) entre los repasos con state 2"
    add_column :flashcard_repetitions, :retrievability, :float,
               comment: "Probabilidad de recordarla que FSRS predecía al momento del repaso (0-1; 0 si era nueva)"
    add_column :flashcard_repetitions, :stability, :float, comment: "Stability (días) DESPUÉS del repaso"
    add_column :flashcard_repetitions, :difficulty, :float, comment: "Difficulty (1-10) DESPUÉS del repaso"
  end
end
