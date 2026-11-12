# Sacar UNA carta de una entrada de la lista, y editar el texto de una carta.
# PRINCIPIO: el frente NUNCA es la palabra en idioma meta (cartas de producción).
class CardsController < ApplicationController
  # GET /terminos/:term_id/carta: las candidatas (FlashcardCandidates, cero llamadas a la IA).
  # Cada una se puede editar antes de crearla.
  def new
    @term = current_language.captured_terms.includes(:ai_responses).find(params[:term_id])
    @candidates = FlashcardCandidates.for(@term)
  end

  # POST /terminos/:term_id/carta. Crear la carta marca la entrada como `learned`: sale de la lista.
  def create
    term = current_language.captured_terms.find(params[:term_id])
    card = current_language.flashcards.new(captured_term: term, card_type: params[:card_type],
                                       front: params[:front], back: params[:back],
                                       extra: params[:extra]&.to_unsafe_h || {})
    if card.save
      changes = { state: :learned }
      # la nota es de la entrada, no de la carta: la comparten todas sus cartas
      changes[:note] = params[:note].to_s.strip.presence if params.key?(:note)
      term.update!(changes)
      flash[:study_link] = true
      redirect_to terms_path, notice: t(".notice", back: card.back)
    else
      redirect_to new_term_card_path(term), alert: t("cards.blank")
    end
  end

  # POST /terminos/:term_id/carta/opcion/:index: el "+ Carta" de una fila de "¿cómo digo?". La carta
  # sale directo de esa opción (FlashcardCandidates, cero IA), sin pasar por su entrada. Se vuelve a
  # la misma página, para agregar otra opción si quieres.
  def option
    term = current_language.captured_terms.includes(:ai_responses).find(params[:term_id])
    candidate = FlashcardCandidates.for(term)[params[:index].to_i] if term.ai_responses.min_by(&:created_at)&.response_json&.dig("detected_case") == "native_language"
    return head :not_found if candidate.nil?

    unless TermSummary.option_phrases(term).include?(candidate[:extra]["option"])
      current_language.flashcards.create!(captured_term: term, **candidate)
      term.update!(state: :learned)
    end
    flash[:study_link] = true
    redirect_to term_path(term), notice: t("cards.create.notice", back: candidate[:back])
  end

  # GET /cartas/:id/editar: desde la sesión de estudio, donde te das cuenta de que está mal redactada.
  def edit
    @card = current_language.flashcards.find(params[:id])
  end

  # PATCH /cartas/:id: solo el texto, NUNCA el estado SRS.
  def update
    card = current_language.flashcards.find(params[:id])
    if card.update(params.permit(:front, :back))
      card.captured_term&.update!(note: params[:note].to_s.strip.presence) if params.key?(:note)
      redirect_to study_path
    else
      redirect_to edit_card_path(card), alert: t("cards.blank")
    end
  end

  # GET /cartas/:id/fuente: el "Ver más" del dorso, bajo demanda (turbo frame perezoso).
  def source
    card = current_language.flashcards.find(params[:id])
    @response = card.captured_term&.ai_responses&.order(:created_at)&.first&.response_json
    render layout: false
  end

  # DELETE /cartas/:id: borrar la carta y su historial de repasos (no se puede deshacer; pide
  # confirmación). Si era la última de su entrada, la entrada vuelve a la lista (Flashcard#return_term_to_list).
  def destroy
    card = current_language.flashcards.find(params[:id])
    card.destroy!
    redirect_to study_path, notice: t(".notice", back: card.back)
  end
end
