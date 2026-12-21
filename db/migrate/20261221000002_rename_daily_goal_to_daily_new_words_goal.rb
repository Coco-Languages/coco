# Michael (21/12/2026): un nombre más específico, porque habrá otras metas diarias
# (minutos con el idioma para Consumir, palabras escritas para Comunicarte).
class RenameDailyGoalToDailyNewWordsGoal < ActiveRecord::Migration[8.0]
  def change
    rename_column :users, :daily_goal, :daily_new_words_goal
    change_column_comment :users, :daily_new_words_goal,
                          from: "Palabras nuevas al día (meta de Entender en el inicio), la que elige en la bienvenida; nil = 7 (DailyActivity::DEFAULT_GOAL)",
                          to: "Meta de palabras nuevas al día (Consumir en el inicio: palabras distintas que llegan a tu lista o tu mazo), la que elige en la bienvenida; nil = 7 (DailyActivity::DEFAULT_NEW_WORDS_GOAL)"
  end
end
