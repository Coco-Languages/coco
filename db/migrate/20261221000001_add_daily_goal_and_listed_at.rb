# El inicio de Paco (Michael, 20/12/2026, coco-hq decisions.md): la meta de Entender y la racha.
class AddDailyGoalAndListedAt < ActiveRecord::Migration[8.0]
  def change
    add_column :users, :daily_goal, :integer,
               comment: "Palabras nuevas al día (meta de Entender en el inicio), la que elige en la bienvenida; nil = 7 (DailyActivity::DEFAULT_GOAL)"
    add_column :captured_terms, :listed_at, :datetime,
               comment: "Cuándo entró a la lista (add_to_list!); nil = nunca, o guardada antes del 21/12/2026. Cuenta para Entender y la racha del día"
  end
end
