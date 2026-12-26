# Sacar UNA carta de una entrada de la lista, y editar el texto de una carta.
# PRINCIPIO: el frente NUNCA es la palabra en idioma meta (cartas de producción).
class CardsController < ApplicationController
  # GET /terminos/:term_id/carta: las candidatas (FlashcardCandidates, cero llamadas a la IA).
  # Cada una se puede editar antes de crearla.
  # ?opcion=N: el "+ Carta" de una fila de "¿cómo digo?": solo las candidatas de esa opción (con tu
  # oración y solo la frase). Se elige antes de crear (Michael, 2026-11-12).
  def new
    @term = find_entry(params[:term_id])
    # la búsqueda de donde vienes (lo que escribiste, la respuesta, el contenido y la oración): viaja con
    # la carta y con el "←" de vuelta a la palabra, para no terminar en la respuesta o el contenido de otra
    @trail = search_trail
    # ?respuesta=ID: la respuesta que se estaba viendo (sin él, la primera de la entrada). Si ya no está, no
    # se ofrecen las cartas de otra
    return redirect_to term_path(@term), alert: t("cards.search_gone") if @term.search_response(params[:respuesta]).nil? && params[:respuesta].present?

    @candidates = FlashcardCandidates.for(@term, response_id: params[:respuesta])
    @candidates = @candidates.select { |card| card[:option] == params[:opcion].to_i } if params[:opcion].present?
  end

  # POST /terminos/:term_id/carta. Crear la carta marca la entrada como `learned`: sale de la lista.
  def create
    term = find_entry(params[:term_id])
    # si esa búsqueda ya no está, la carta se guarda igual (el texto lo elegiste tú), sin oración ni origen
    source = term.search_response(params[:response_id])
    content = card_content(source)
    card = current_language.flashcards.new(captured_term: term, card_type: params[:card_type],
                                       front: params[:front], back: params[:back],
                                       extra: params[:extra]&.to_unsafe_h || {},
                                       source_response: source, content: content)
    if card.save
      term.update!(state: :learned)
      # la nota es de la entrada, no de la carta: la comparten todas sus cartas
      term.edit_note!(params[:note], was: params[:note_was]) if params.key?(:note)
      # /estudiar es el mazo del idioma activo; una entrada de otro (find_entry) no sale ahí
      flash[:study_link] = active_language?
      # una opción de "¿cómo digo?": de vuelta al término (la misma búsqueda), para agregar otra opción
      back_to = card.extra.to_h["option"] || !active_language? ? term_path(term, **search_trail) : terms_path
      # hecha desde un texto: de vuelta a leer, en la oración donde estabas
      back_to = content_path(content, anchor: ("frase-#{params[:frase].to_i}" if params[:frase].present?)) if content && params[:contenido].present?
      redirect_to back_to, notice: t(".notice", front: card.front, back: card.back)
    else
      # sin texto: a elegir otra vez, con la misma búsqueda y la misma opción
      redirect_to new_term_card_path(term, **search_trail, opcion: params[:opcion].presence), alert: t("cards.blank")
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
      card.captured_term&.edit_note!(params[:note], was: params[:note_was]) if params.key?(:note)
      redirect_to study_path
    else
      redirect_to edit_card_path(card), alert: t("cards.blank")
    end
  end

  # GET /cartas/:id/fuente: el "Ver más" del dorso, bajo demanda (turbo frame perezoso).
  def source
    card = current_language.flashcards.find(params[:id])
    @response = card.answer
    render layout: false
  end

  # DELETE /cartas/:id: borrar la carta y su historial de repasos (no se puede deshacer; pide
  # confirmación). Si era la última de su entrada, la entrada vuelve a la lista (Flashcard#return_term_to_list).
  def destroy
    card = current_language.flashcards.find(params[:id])
    card.destroy!
    redirect_to study_path, notice: t(".notice", back: card.back)
  end

  private

  # El contenido de Consumir de donde sale la carta. Venías de buscar (?contenido=, aunque vacío): el de
  # ESA búsqueda, que puede no ser el de la respuesta si la búsqueda la reusó (la misma oración en dos
  # canciones, o primero suelta y después en una canción); vacío = de ninguno. Desde la lista: el de la
  # respuesta, donde se hizo esa búsqueda. Siempre uno de tu biblioteca y tu idioma (revisión de
  # Michael a coco#99).
  def card_content(response)
    params.key?(:contenido) ? library_content(params[:contenido]) : library_content(response&.content_id)
  end
end
