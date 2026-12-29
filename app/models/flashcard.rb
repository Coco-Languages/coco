# Carta del mazo V1. Ver coco-hq/archive/VERSION1_TASKS.md sección 4 para por qué no es un Item `memorize`.
#
# PRINCIPIO DE DISEÑO: el frente NUNCA es la palabra/frase en idioma meta. Son cartas de
# PRODUCCIÓN — el frente da la pista (definición, traducción, frase en nativo) y el estudiante
# tiene que producir la versión en idioma meta.
#
# front/back se materializan al crear, NO se derivan en vivo de ai_responses.response_json:
# así son editables a mano y no se rompen si el prompt cambia. La definición de hoy sigue
# disponible vía captured_term (AiResponse#answer) para el "Ver más" del dorso.
class Flashcard < ApplicationRecord
  belongs_to :user
  belongs_to :language
  belongs_to :captured_term, optional: true
  # el contenido de Consumir de donde salió su búsqueda (nil: de otra parte o carta propia)
  belongs_to :content, optional: true
  # la búsqueda exacta de donde salió; nil = no se sabe, y entonces no se adivina (#answer)
  belongs_to :ai_response, optional: true
  has_many :repetitions, class_name: 'FlashcardRepetition', dependent: :destroy

  # definition         => frente: el significado completo en meta, con la palabra tapada (la traducción es pista, CardHints); dorso: el término
  # term_translation   => frente: la traducción al nativo ("muffled, dull"); dorso: el término
  # phrase_translation => frente: frase en nativo; dorso: la misma frase en meta
  enum :card_type, { definition: 0, term_translation: 1, phrase_translation: 2 }, prefix: :type

  # El estado FSRS (lib/fsrs.rb). Una carta nueva es learning, step 0, sin stability.
  enum :state, { learning: 1, review: 2, relearning: 3 }, prefix: :srs

  validates :front, :back, presence: true

  # La búsqueda de donde sale la carta (CapturedTerm#search_response): ella y su oración. Sin oración, la carta
  # queda sin oración: nil es nil, no se toma la de la entrada (Opción A, Michael, 23/12/2026). El
  # contenido NO sale de aquí: una respuesta reusada guarda el de la primera vez, y la carta es del
  # contenido donde la hiciste (lo pone quien la crea, validado; revisión de Michael a coco#99).
  # En «¿cómo digo?», la oración con sus erratas corregidas (SentenceFix), la misma del frente.
  def source_response=(response)
    self.ai_response = response
    self.context = response&.sentence_fix&.sentence.presence
  end

  # Lo que hay detrás de la carta hoy (pistas, región, «Ver más»): la búsqueda de donde salió. Si no se
  # sabe cuál fue, lo que dice su acepción, igual para todas las búsquedas de la entrada; y sin acepción,
  # nada: mejor sin pista que con la de otro significado (Michael, 26/12/2026).
  def answer
    ai_response ? ai_response.answer : captured_term&.sense_answer
  end

  # ¿Hay algo que enseñar en «Ver más»?
  def source?
    answer.present?
  end

  # Lo que #answer lee de cada carta: precargado, un mazo no hace consultas por fila.
  WITH_ANSWER = [ { ai_response: { captured_term: CapturedTerm::WITH_SENSE } },
                  { captured_term: [ *CapturedTerm::WITH_SENSE, { user: { user_languages: :language } } ] } ].freeze

  before_create :set_srs_defaults
  after_destroy :return_term_to_list

  # La cola del día. EL HORIZONTE ES EL FIN DEL DÍA DE ESTUDIO (las 4 am de mañana, en la zona
  # del usuario: Fsrs.day_start), NO "AHORA" — mismo criterio que el mazo
  # viejo (User#cards_due_today). Es lo que hace que el día se pueda cerrar de una sentada:
  # una carta en aprendizaje reagendada a +10 minutos sigue dentro de la cola, así que salir de
  # la página y volver enseguida no la esconde. El next_action_date solo ORDENA dentro del día.
  scope :due, -> { where('next_action_date < ?', Fsrs.day_start + 1.day).order(:next_action_date) }

  # La carta que toca ahora: la primera de `due`, salvo que sea la que acabas de contestar y
  # quede otra en la cola. Sin esto, al final de la sesión una carta fallada (+1 min) siempre
  # va antes que las que esperan su paso de +10 min, y sale una y otra vez seguida (Michael,
  # 2026-12-06). Igual que Anki (rslib queue/learning.rs, requeue_learning_entry: si saldría
  # otra vez enseguida, la pone detrás de la siguiente). Llámalo sobre las cartas de un mazo.
  def self.next_due
    first, second = due.limit(2).to_a
    # nil = nunca contestada (nueva): no puede ser la recién contestada. También evita que en un
    # mazo sin estudiar `nil == maximum (nil)` la salte por error.
    return first if second.nil? || first.last_action_date.nil?

    # ¿Es la primera la última que contestaste? maximum mira TODO el mazo (no solo la cola): si tu
    # última respuesta sacó otra carta de hoy, el máximo es de esa, y la primera sale normal.
    first.last_action_date == maximum(:last_action_date) ? second : first
  end

  # Las que ya se cerraron hoy: estudiadas hoy y agendadas más allá de hoy (o sea, graduadas
  # fuera de la cola). `due` y `finished_today` son disjuntas, así que due + finished es el
  # total del día y no se mueve mientras estudias — el contador no baila.
  scope :finished_today, lambda {
    where('last_action_date >= ? AND next_action_date >= ?', Fsrs.day_start, Fsrs.day_start + 1.day)
  }

  # El progreso del día para la barra de /estudiar (Paco y Michael, 2026-11-12; maqueta en
  # coco-hq NOW.md). Llámalo sobre las cartas de un mazo: `user_language.flashcards.day_progress`.
  #   done      = terminadas por hoy (finished_today)
  #   one_left  = en la cola, vistas hoy, les falta 1 acierto: media carta fuerte en la barra
  #   two_left  = en la cola, vistas hoy, les faltan 2 (nuevas que fallaste o que acabas de ver)
  #   unseen    = en la cola, aún no vistas hoy
  # total = done + la cola: no se mueve mientras estudias (solo si añades cartas).
  def self.day_progress
    day = Fsrs.day_start
    queue = due.unscope(:order).pluck(:state, :step, :last_action_date)
    progress = { total: finished_today.count + queue.size, done: finished_today.count, one_left: 0, two_left: 0, unseen: 0 }
    queue.each do |state, step, last|
      next progress[:unseen] += 1 if last.nil? || last < day

      progress[new(state: state, step: step).steps_left > 1 ? :two_left : :one_left] += 1
    end
    progress
  end

  # Los anchos de la barra, en %: [fuerte, claro]. Fuerte = listas + media carta por cada una a la
  # que le falta un acierto; claro = el resto de lo ya visto hoy.
  def self.bar_widths(progress)
    total = progress[:total].to_f
    return [0, 0] if total.zero?

    [(progress[:done] + progress[:one_left] * 0.5), (progress[:one_left] * 0.5 + progress[:two_left])]
      .map { |n| (n * 100 / total).round(1) }
  end

  # Los puntitos de la carta: cuántos aciertos seguidos pide mientras aprende (nueva: 2, olvidada
  # en repaso: 1) y cuántos le faltan. Una carta de repaso no lleva puntitos (steps_total 0).
  def steps_total
    if srs_learning? then Fsrs::LEARNING_STEPS.size
    elsif srs_relearning? then Fsrs::RELEARNING_STEPS.size
    else 0
    end
  end

  def steps_left
    return 1 if steps_total.zero?

    (steps_total - step.to_i).clamp(1, steps_total)
  end

  # quality: wrong | hard | good | easy. hints_used: cuántas pistas viste (CardHints.grade ya
  # bajó la nota si hacía falta).
  def study(quality, hints_used: 0)
    rating = Fsrs::RATINGS.fetch(quality.to_s)
    now = Time.zone.now
    before = fsrs_card
    result = Fsrs.review(before, rating, now, fuzz: false)
    due = balanced_due(result, now)

    repetitions.create!(interval: interval, quality: rating, days_late: days_late(now),
                        scheduler: Fsrs::SCHEDULER, state: state, retrievability: Fsrs.retrievability(before, now),
                        stability: result.card.stability, difficulty: result.card.difficulty, hints_used: hints_used)
    update_streak(rating)
    self.state = result.card.state
    self.step = result.card.step
    self.stability = result.card.stability
    self.difficulty = result.card.difficulty
    self.interval = (due - now) / 1.day
    self.last_action_quality = rating
    self.last_action_date = now
    self.next_action_date = due
    save!
  end

  # Qué botones mostrar y a cuánto empuja cada uno (sin fuzz: el real puede variar ±unos días).
  # Siempre los cuatro, como Anki.
  def study_buttons
    now = Time.zone.now
    Fsrs::RATINGS.to_h do |quality, rating|
      [quality.to_sym, human_interval(Fsrs.review(fsrs_card, rating, now, fuzz: false).interval)]
    end
  end

  def times_studied
    repetitions.size
  end

  # La región de lo que hay que producir, para el FRENTE (Michael, 2026-11-12): "peanut butter" es
  # crema de cacahuate en México y mantequilla de maní en otros lados; sin región no sabes cuál se
  # pide. Sale de la respuesta con la que se hizo la carta (cero IA, vale para cartas viejas): en
  # "¿cómo digo?", la región de ESA opción; si no, la de la acepción. nil si se usa en todo el idioma.
  def region
    data = answer
    known = DictionaryAnswer.new(data)
    if known.native? then known.option(extra.to_h["option"], back)&.dig("region").presence
    elsif known.target? then data["region"].presence
    end
  end

  # La oración de la carta para el dorso, salvo que repita lo que pedía el frente. En «¿cómo digo?» con
  # tu oración, el frente ES tu oración (FlashcardCandidates.from_native) y el dorso la enseñaba dos
  # veces: arriba lo que pedía y abajo entre comillas (Michael, 2026-12-28). Sin mayúsculas, espacios
  # ni signos en los extremos: "I applied for unemployment benefits." repite "I applied for unemployment benefits".
  def quote
    context unless Flashcard.bare_text(context) == Flashcard.bare_text(front)
  end

  # ¿La oración está en tu idioma? En «¿cómo digo?» la buscaste en tu idioma: su 🔊 va con la voz de tu
  # idioma, no la del meta (Michael, 2026-12-28: leía el inglés con voz en español).
  def quote_in_native?
    DictionaryAnswer.new(answer).native?
  end

  def self.bare_text(text)
    text.to_s.squish.downcase.gsub(/\A[[:punct:][:space:]]+|[[:punct:][:space:]]+\z/, "")
  end

  private

  # Cuándo vuelve una graduada: el día menos cargado del rango del fuzz (Fsrs.balanced_days),
  # contando las cartas de este mazo que ya vencen cada día. Las de aprendizaje vuelven en
  # minutos y las de más de 90 días llevan fuzz normal.
  def balanced_due(result, now)
    return result.due unless result.card.state == :review

    days = result.interval.round
    min_ivl, max_ivl = Fsrs.fuzz_range(days)
    window = Flashcard.where(user_id: user_id, language_id: language_id).where.not(id: id)
                      .where(next_action_date: Fsrs.day_start(now + min_ivl.days)...Fsrs.day_start(now + max_ivl.days) + 1.day)
                      .pluck(:next_action_date, :captured_term_id)
    day = ->(date) { Fsrs.elapsed_days(now, date) }
    counts = window.map { |date, _| day.(date) }.tally
    siblings = captured_term_id ? window.select { |_, term| term == captured_term_id }.map { |date, _| day.(date) } : []

    chosen = Fsrs.balanced_days(days, counts, siblings)
    (chosen ? now + chosen.days.to_i : now + Fsrs.fuzzed(days.days).to_i)
  end

  def fsrs_card
    Fsrs::Card.new(state: state.to_sym, step: step, stability: stability, difficulty: difficulty,
                   last_review: last_action_date)
  end

  # Solo en graduadas: cuántos días tarde llega al repaso (lo de aprendizaje vive dentro del día).
  def days_late(now)
    return unless srs_review? && next_action_date

    Fsrs.elapsed_days(next_action_date, now)
  end

  # Positiva = aciertos seguidos; negativa = fallos seguidos.
  def update_streak(rating)
    streak = repetition_streak.to_i
    self.repetition_streak = rating == 1 ? [streak, 0].min - 1 : [streak, 0].max + 1
  end

  def human_interval(days)
    return I18n.t('intervals.minutes', count: [(days * 24 * 60).round, 1].max) if days < 1.0 / 24
    return I18n.t('intervals.hours', count: (days * 24).round) if days < 1
    return I18n.t('intervals.days', count: days.round) if days < 30
    return I18n.t('intervals.months', count: (days / 30).round) if days < 365

    I18n.t('intervals.years', count: (days / 365).round(1))
  end

  # Solo rellena lo que venga vacío, para poder crear una carta con estado SRS ya avanzado
  # (importar un mazo, sembrar datos de prueba).
  def set_srs_defaults
    self.next_action_date ||= Time.zone.now
    self.state ||= :learning
    self.step ||= 0 if srs_learning? || srs_relearning?
    self.interval ||= 0
    self.repetition_streak ||= 0
  end

  # Borraste la última carta de una entrada: vuelve a tu lista (no se pierde la captura; si no la
  # quieres, se descarta desde ahí). Si le quedan otras cartas, sigue `learned`.
  def return_term_to_list
    return unless captured_term&.state_learned? && captured_term.flashcards.none?

    captured_term.update!(state: :on_list)
  end
end
