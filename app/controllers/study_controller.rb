# Sesión de estudio del mazo V1.
#
# SIN CALIFICACIÓN AUTOMÁTICA: escribes, revelas, y TÚ decides (un sinónimo válido no es fallar).
# Cada calificación se guarda al instante. La cola es `due` (horizonte: fin del día) ordenada por
# next_action_date: una carta sin graduar vuelve a +1 o +10 min, así que queda detrás de las que ya
# tocaban y reaparece más adelante en la sesión. Nunca sale dos veces seguida si queda otra
# (Flashcard.next_due).
class StudyController < ApplicationController
  # GET /estudiar
  def show
    @progress = current_language.flashcards.day_progress
    @finished = @progress[:done]
    @card = current_language.flashcards.includes(:captured_term).next_due
    @hints = @card ? CardHints.for(@card) : []
    # sin cartas: el final de Repasar muestra la racha y el avance de hoy
    @activity = DailyActivity.new(current_user, current_language) unless @card
  end

  # PATCH /estudiar/:id: quality wrong | hard | good | easy, hints_used (cuántas pistas abriste).
  # Con pista la nota se topa en el servidor también (CardHints.grade), no solo en los botones.
  def grade
    card = current_language.flashcards.find(params[:id])
    if CardHints::QUALITIES.include?(params[:quality])
      # la barra de la página siguiente arranca desde aquí y crece (cada respuesta recarga la página)
      flash[:bar_from] = Flashcard.bar_widths(current_language.flashcards.day_progress)
      quality, hints_used = CardHints.grade(card, params[:quality], params[:hints_used])
      card.study(quality, hints_used: hints_used)
      # salió de hoy: la página siguiente anima el "+1" junto al contador
      flash[:card_done] = true if card.next_action_date >= Fsrs.day_start + 1.day
    end
    redirect_to study_path
  end
end
