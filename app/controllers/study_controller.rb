# Sesión de estudio del mazo V1.
#
# SIN CALIFICACIÓN AUTOMÁTICA: escribes, revelas, y TÚ decides (un sinónimo válido no es fallar).
# Cada calificación se guarda al instante. La cola es `due` (horizonte: fin del día) ordenada por
# next_action_date: una carta sin graduar vuelve a +1 o +10 min, así que queda detrás de las que ya
# tocaban y reaparece más adelante en la sesión.
class StudyController < ApplicationController
  # GET /estudiar
  def show
    due = current_language.flashcards.due
    @remaining = due.count
    @finished = current_language.flashcards.finished_today.count
    @card = due.includes(:captured_term).first
  end

  # PATCH /estudiar/:id: quality wrong | hard | good | easy
  def grade
    card = current_language.flashcards.find(params[:id])
    card.study(params[:quality]) if %w[wrong hard good easy].include?(params[:quality])
    redirect_to study_path
  end
end
