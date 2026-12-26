# Mazo V1 (ver coco-hq/archive/VERSION1_TASKS.md sección 4).
class Api::V1::FlashcardsController < Api::BaseController
  before_action :authenticate_user!
  include StudyLanguage

  # GET /api/v1/captured_terms/:id/flashcard_candidates
  # Las cartas que se pueden sacar de esta entrada. No crea nada.
  # response_id (opcional): la respuesta que la extensión está mostrando (search_json); sin él, la primera.
  # 404 si esa búsqueda ya no está (se rechazó en otra pestaña): nunca las cartas de otra.
  def candidates
    term = find_term || return
    return render json: { error: I18n.t("api.search_gone") }, status: :not_found if params[:response_id].present? && term.search_response(params[:response_id]).nil?

    render json: { candidates: FlashcardCandidates.for(term, response_id: params[:response_id]) }
  end

  # POST /api/v1/flashcards
  # params: captured_term_id (opcional), card_type, front, back, extra, note (opcional: la nota
  # de la entrada, que comparten todas sus cartas), response_id (opcional: el de la candidata; de esa
  # búsqueda sale la oración de la carta; sin él, la primera de la entrada; si ya no está, sin oración)
  # Crear la carta marca la entrada como `learned` — ya se procesó, sale de la lista.
  def create
    term = params[:captured_term_id].present? ? (find_term(params[:captured_term_id]) || return) : nil

    extra = params[:extra].presence || {}
    if params[:card_type].to_s == "custom"
      extra = extra.respond_to?(:to_unsafe_h) ? extra.to_unsafe_h : extra.to_h
      saved = { "front" => params[:front], "back" => params[:back], "hint" => extra["hint"], "note" => extra["note"] }
      extra = extra.merge("review" => CardReview.history(extra["review"], saved))
    end

    flashcard = @user_language.flashcards.new(
      captured_term: term,
      card_type: params[:card_type],
      front: params[:front],
      back: params[:back],
      extra: extra,
      source_response: term&.search_response(params[:response_id]),
      # sin contenido: la extensión busca fuera de Consumir, y la carta es de ESTA búsqueda, no del
      # contenido que una respuesta reusada traiga de antes (revisión de Michael a coco#99)
      content: nil
    )

    return render json: { error: flashcard.errors.full_messages.to_sentence }, status: :unprocessable_content unless flashcard.save

    term&.update!(state: :learned)
    term&.edit_note!(params[:note], was: params[:note_was]) if params.key?(:note)
    render json: { flashcard: flashcard_json(flashcard) }
  rescue ArgumentError => e # card_type fuera del enum
    render json: { error: e.message }, status: :unprocessable_content
  end

  # POST /api/v1/flashcards/review — carta propia: la revisión opcional de Coco antes de crearla.
  # params: front, back, hint, note. Devuelve { ok, reason, card: {front, back, hint, note}, meta };
  # nunca falla por la IA (CardReview: cualquier error = ok). Crear sigue siendo POST /flashcards
  # con card_type custom y extra { hint, note, review }.
  def review
    card = CardReview::FIELDS.to_h { |field| [ field, params[field] ] }
    return render json: { error: I18n.t("cards.blank") }, status: :unprocessable_content if card["front"].blank? || card["back"].blank?

    render json: CardReview.review(card, target_language: @user_language.language, native_language: @native_language)
  end

  # GET /api/v1/flashcards — el mazo completo
  def index
    cards = @user_language.flashcards.includes(Flashcard::WITH_ANSWER).order(created_at: :desc)
    render json: {
      flashcards: cards.map { |f| flashcard_json(f) },
      due_count: @user_language.flashcards.due.count
    }
  end

  # GET /api/v1/flashcards/due — la cola completa de la sesión.
  # Se devuelve la lista entera, no una carta: el frontend lleva la cola en memoria y reinserta
  # las que siguen en aprendizaje unas posiciones más adelante (como Anki). Cada calificación
  # se manda al servidor al instante, así que salirse de la página no pierde progreso — solo
  # la posición en la cola.
  def due
    cards = @user_language.flashcards.due.includes(Flashcard::WITH_ANSWER)
    render json: {
      flashcards: cards.map { |f| flashcard_json(f) },
      remaining: cards.size,
      finished_today: @user_language.flashcards.finished_today.count,
      # lo mismo que la barra de /estudiar (Flashcard.day_progress)
      progress: @user_language.flashcards.day_progress
    }
  end

  # GET /api/v1/flashcards/:id/source — el "Ver más" del dorso.
  # Se carga BAJO DEMANDA, no en el payload de estudio: el response_json pesa ~4KB por carta.
  def source
    card = find_card || return
    term = card.captured_term
    return render json: { captured_term: nil, response: nil } if term.nil?

    render json: {
      captured_term: term.attributes.slice('id', 'term', 'context', 'translation', 'frequency_level'),
      response: card.answer
    }
  end

  # PUT /api/v1/flashcards/:id/study — params: quality ('wrong'|'hard'|'good'|'easy'), hints_used
  # (opcional, cuántas pistas vio: topa la nota igual que la web, CardHints.grade). La califica el estudiante, no la máquina: no se compara lo que escribió con el dorso.
  def study
    card = find_card || return
    quality = params[:quality].to_s
    unless %w[wrong hard good easy].include?(quality)
      return render json: { error: 'quality debe ser wrong, hard, good o easy' }, status: :unprocessable_content
    end

    quality, hints_used = CardHints.grade(card, quality, params[:hints_used])
    card.study(quality, hints_used: hints_used)
    render json: { flashcard: flashcard_json(card) }
  end

  # PUT /api/v1/flashcards/:id — editar el texto de la carta a mano.
  # params: front, back (cualquiera de los dos, o ambos)
  #
  # Solo toca el contenido, NUNCA el estado SRS: corregir una definición mal redactada no
  # debería reiniciar el calendario de una carta que ya llevas meses repasando.
  def update
    card = find_card || return

    cambios = params.slice(:front, :back).to_unsafe_h.reject { |_, v| v.nil? }
    return render json: { error: 'Nada que actualizar' }, status: :unprocessable_content if cambios.empty?

    return render json: { flashcard: flashcard_json(card) }, status: :ok if card.update(cambios)

    render json: { error: card.errors.full_messages.to_sentence }, status: :unprocessable_content
  end

  # DELETE /api/v1/flashcards/:id
  def destroy
    card = find_card || return
    card.destroy!
    render json: { ok: true }
  end

  private

  def find_card
    card = @user_language.flashcards.find_by(id: params[:id])
    render json: { error: 'Flashcard no encontrada' }, status: :not_found if card.nil?
    card
  end

  def find_term(id = params[:id])
    term = @user_language.captured_terms.find_surviving(id)
    render json: { error: 'CapturedTerm no encontrado' }, status: :not_found if term.nil?
    term
  end

  def flashcard_json(card)
    card.attributes
        # `state` lo necesita el frontend: review = graduada, sale de la cola de la sesión;
        # learning/relearning, la carta se reinserta más adelante (learning steps).
        .slice('id', 'card_type', 'front', 'back', 'extra', 'captured_term_id', 'state', 'step',
               'next_action_date', 'interval', 'repetition_streak', 'created_at')
        .merge('has_source' => card.source?,
               # la oración real donde apareció el término. Viaja en el payload de estudio (no
               # detrás del "Ver más") a propósito: la carta debe quedarse atada al contexto en
               # el que se capturó, que es el principio de la metodología. Es una sola línea;
               # lo pesado (response_json completo) sigue siendo bajo demanda.
               'context' => card.context,
               # tu nota sobre la entrada: va en el dorso, debajo de la respuesta
               'note' => card.note,
               # los cuatro botones y a cuánto empuja cada uno
               'study_buttons' => card.study_buttons,
               # los puntitos de la carta (0 = de repaso, sin puntitos)
               'steps_total' => card.steps_total, 'steps_left' => card.steps_left)
  end
end
