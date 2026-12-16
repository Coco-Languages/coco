# Sacar UNA carta de una entrada de la lista, y editar el texto de una carta.
# PRINCIPIO: el frente NUNCA es la palabra en idioma meta (cartas de producción).
class CardsController < ApplicationController
  # GET /terminos/:term_id/carta: las candidatas (FlashcardCandidates, cero llamadas a la IA).
  # Cada una se puede editar antes de crearla.
  # ?opcion=N: el "+ Carta" de una fila de "¿cómo digo?": solo las candidatas de esa opción (con tu
  # oración y solo la frase). Se elige antes de crear (Michael, 2026-11-12).
  def new
    @term = current_language.captured_terms.includes(:ai_responses).find(params[:term_id])
    # ?respuesta=ID: la respuesta que se estaba viendo (sin él, la primera de la entrada)
    @candidates = FlashcardCandidates.for(@term, response_id: params[:respuesta])
    @candidates = @candidates.select { |card| card[:option] == params[:opcion].to_i } if params[:opcion].present?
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
      # una opción de "¿cómo digo?": de vuelta al término, para agregar otra opción si quieres
      back_to = card.extra.to_h["option"] ? term_path(term) : terms_path
      redirect_to back_to, notice: t(".notice", front: card.front, back: card.back)
    else
      redirect_to new_term_card_path(term), alert: t("cards.blank")
    end
  end

  # GET /cartas/:id/editar: desde la sesión de estudio, donde te das cuenta de que está mal redactada.
  def edit
    @card = current_language.flashcards.find(params[:id])
  end

  # PATCH /cartas/:id: solo el texto, NUNCA el estado SRS.
  def update
    card = current_language.flashcards.find(params[:id])
    changes = params.permit(:front, :back).to_h
    # carta propia: la pista y la nota son suyas (extra), no de una entrada
    if card.type_custom?
      extra = card.extra.to_h
      extra["hint"] = params[:hint].to_s.strip.presence if params.key?(:hint)
      extra["note"] = params[:note].to_s.strip.presence if params.key?(:note)
      changes[:extra] = extra.compact
    end
    if card.update(changes)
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
