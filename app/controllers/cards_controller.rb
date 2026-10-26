# Sacar UNA carta de una entrada de la lista, y editar el texto de una carta.
# PRINCIPIO: el frente NUNCA es la palabra en idioma meta (cartas de producción).
class CardsController < ApplicationController
  CARD_TYPE_LABEL = { "definition" => "Definición", "term_translation" => "Traducción",
                      "phrase_translation" => "Frase" }.freeze
  CARD_TYPE_HELP = { "definition" => "Lees la definición y produces la palabra.",
                     "term_translation" => "Lees la traducción y produces la palabra.",
                     "phrase_translation" => "Lees la frase en tu idioma y la traduces entera." }.freeze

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
      term.update!(state: :learned)
      flash[:study_link] = true
      redirect_to terms_path, notice: "“#{card.back}” añadido a tu mazo."
    else
      redirect_to new_term_card_path(term), alert: "El frente y el dorso no pueden quedar vacíos."
    end
  end

  # GET /cartas/:id/editar: desde la sesión de estudio, donde te das cuenta de que está mal redactada.
  def edit
    @card = current_language.flashcards.find(params[:id])
  end

  # PATCH /cartas/:id: solo el texto, NUNCA el estado SRS.
  def update
    card = current_language.flashcards.find(params[:id])
    if card.update(params.permit(:front, :back))
      redirect_to study_path
    else
      redirect_to edit_card_path(card), alert: "El frente y el dorso no pueden quedar vacíos."
    end
  end

  # GET /cartas/:id/fuente: el "Ver más" del dorso, bajo demanda (turbo frame perezoso).
  def source
    card = current_language.flashcards.find(params[:id])
    @response = card.captured_term&.ai_responses&.order(:created_at)&.first&.response_json
    render layout: false
  end
end
