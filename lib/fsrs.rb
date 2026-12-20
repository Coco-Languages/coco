# FSRS-6: el planificador que usa Anki desde 23.10 (y el de py-fsrs 6.x, del que esto es un
# port línea a línea). Reemplaza al SM-2 de 1987 que heredamos del mazo viejo.
#
# El modelo, en una frase: cada carta tiene una MEMORIA con dos números.
#   - stability (S): días hasta que la probabilidad de recordarla baja al 90%.
#   - difficulty (D): 1 (fácil) a 10 (difícil); frena cuánto crece S con cada acierto.
# Con eso se calcula R, la probabilidad de recordarla HOY (cae con los días desde el último
# repaso), y la carta se agenda para cuando R vaya a bajar a DESIRED_RETENTION.
#
# Lo que esto arregla frente al SM-2:
#   - Los repasos tardíos cuentan: acertar una carta que llevaba 20 días vencida sube S mucho
#     más que acertarla a tiempo (R era más baja, el acierto dice más). SM-2 lo ignoraba.
#   - Los parámetros por defecto salen de ~700 millones de repasos reales de Anki; el mismo
#     nivel de retención cuesta ~20-30% menos repasos que SM-2.
#   - "Fuzz": las cartas que añadiste el mismo día no viajan siempre juntas.
#
# Este módulo es matemática pura (sin ActiveRecord); Flashcard lo usa.
module Fsrs
  # Parámetros por defecto de FSRS-6 (py-fsrs 6.3.2). Con ~1.000 repasos propios se podrían
  # optimizar por usuario (el optimizador de py-fsrs); hasta entonces, estos.
  PARAMS = [
    0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
    1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542
  ].freeze

  DECAY = -PARAMS[20]
  FACTOR = 0.9**(1 / DECAY) - 1

  # Qué planificador agenda: va en cada repaso (flashcard_repetitions.scheduler). Cambia esto si
  # cambian la versión, PARAMS, los pasos, la retención deseada o cómo se ordenan los botones
  # ('-ordered' desde 2026-12-18: ver ordered_days).
  SCHEDULER = 'fsrs-6.3.2-default-ordered'.freeze

  DESIRED_RETENTION = 0.9 # el default de Anki: 90% de aciertos en los repasos
  MAXIMUM_INTERVAL = 36_500 # días

  # Los de Anki por defecto. La cola del día llega hasta el fin del día, así que una carta a
  # +1 min o +10 min no se esconde: solo se pone detrás de las que ya tocaban.
  LEARNING_STEPS = [1.minute, 10.minutes].freeze
  RELEARNING_STEPS = [10.minutes].freeze

  STABILITY_MIN = 0.001
  FUZZ_RANGES = [[2.5, 7.0, 0.15], [7.0, 20.0, 0.1], [20.0, Float::INFINITY, 0.05]].freeze

  # Los botones de la UI → la nota de FSRS (Again, Hard, Good, Easy)
  RATINGS = { 'wrong' => 1, 'hard' => 2, 'good' => 3, 'easy' => 4 }.freeze

  # state: :learning, :review o :relearning. Una carta nueva es :learning, step 0, sin memoria.
  # step: el paso de aprendizaje (índice en LEARNING_STEPS / RELEARNING_STEPS); nil en :review.
  Card = Struct.new(:state, :step, :stability, :difficulty, :last_review, keyword_init: true)

  # La carta después del repaso, cuándo vuelve, y el intervalo en días (float) hasta entonces.
  Result = Struct.new(:card, :due, :interval, keyword_init: true)

  module_function

  def new_card
    Card.new(state: :learning, step: 0)
  end

  # Probabilidad de recordarla en `now` (0 si nunca se ha estudiado).
  def retrievability(card, now)
    return 0.0 if card.stability.nil? || card.last_review.nil?

    (1 + FACTOR * elapsed_days(card.last_review, now) / card.stability)**DECAY
  end

  # rating: 1..4. fuzz: false para anunciar el intervalo en los botones (sin azar).
  # ordered: false = py-fsrs tal cual, sin la regla de botones ordenados (solo para el spec que
  # cuadra con py-fsrs).
  def review(card, rating, now, fuzz: true, ordered: true)
    raise ArgumentError, "rating debe ser 1..4, no #{rating.inspect}" unless (1..4).cover?(rating)

    after, delay = schedule(card, rating, now)
    delay = ordered_days(card, rating, now).days if ordered && after.state == :review && rating > 1
    delay = fuzzed(delay) if fuzz && after.state == :review
    after.last_review = now
    # en segundos, no en días de calendario: un cambio de horario (DST) no estira el intervalo
    Result.new(card: after, due: now + delay.to_f, interval: delay.to_f / 1.day)
  end

  # La carta después del repaso (sin last_review) y cuánto falta para que vuelva, sin fuzz.
  def schedule(card, rating, now)
    card = card.dup
    remember(card, rating, now)

    delay =
      case card.state
      when :learning then step_delay(card, rating, LEARNING_STEPS)
      when :relearning then step_delay(card, rating, RELEARNING_STEPS)
      when :review
        if rating == 1 && RELEARNING_STEPS.any?
          card.state = :relearning
          card.step = 0
          RELEARNING_STEPS[0]
        else
          next_interval(card.stability).days
        end
      else raise ArgumentError, "estado desconocido: #{card.state.inspect}"
      end
    [ card, delay ]
  end

  # La regla de Anki que py-fsrs no tiene (Michael, 2026-12-18): cada botón da al menos un día
  # más que el anterior, Regular ≤ Bien < Fácil. Con días enteros y dificultad alta, Regular y
  # Bien redondeaban al mismo intervalo ("2 días" y "2 días"), y el botón no decía nada.
  # Solo entre botones que gradúan (o siguen en repaso); los pasos en minutos no se tocan.
  # Como Anki (rslib/src/scheduler/states/review.rs): Regular = min(Regular, Bien),
  # Bien = max(Bien, Regular + 1), Fácil = max(Fácil, Bien + 1).
  def ordered_days(card, rating, now)
    after, delay = schedule(card, rating, now)
    return nil unless after.state == :review

    days = (delay / 1.day).round
    if rating == 2
      good, good_delay = schedule(card, 3, now)
      days = [ days, (good_delay / 1.day).round ].min if good.state == :review
    elsif rating > 2
      previous = ordered_days(card, rating - 1, now)
      days = [ days, previous + 1 ].max if previous
    end
    days.clamp(1, MAXIMUM_INTERVAL)
  end

  # Actualiza S y D. Tres casos: primer repaso (valores iniciales por nota), repaso el mismo
  # día (fórmula de corto plazo: casi no mueve S) o repaso en otro día (la de largo plazo).
  def remember(card, rating, now)
    if card.stability.nil? || card.difficulty.nil?
      card.stability = initial_stability(rating)
      card.difficulty = initial_difficulty(rating).clamp(1.0, 10.0)
      return
    end

    card.stability =
      if card.last_review && elapsed_days(card.last_review, now) < 1
        short_term_stability(card.stability, rating)
      else
        next_stability(card.difficulty, card.stability, retrievability(card, now), rating)
      end
    card.difficulty = next_difficulty(card.difficulty, rating)
  end

  # Los pasos de aprendizaje: Mal vuelve al primero, Bien avanza (y gradúa en el último),
  # Fácil gradúa ya, Regular repite el paso (en el primero, a medio camino del segundo).
  def step_delay(card, rating, steps)
    graduate = steps.empty? || (card.step >= steps.size && rating > 1) ||
               rating == 4 || (rating == 3 && card.step + 1 >= steps.size)
    if graduate
      card.state = :review
      card.step = nil
      return next_interval(card.stability).days
    end

    case rating
    when 1
      card.step = 0
      steps[0]
    when 2
      if card.step.zero? then steps.size == 1 ? steps[0] * 1.5 : (steps[0] + steps[1]) / 2.0
      else steps[card.step]
      end
    when 3
      card.step += 1
      steps[card.step]
    end
  end

  # Días enteros hasta que R baje a DESIRED_RETENTION (con 0.9, justo S).
  def next_interval(stability)
    days = (stability / FACTOR * (DESIRED_RETENTION**(1 / DECAY) - 1)).round
    days.clamp(1, MAXIMUM_INTERVAL)
  end

  # El día de estudio empieza a las 4 am, como en Anki ("Next day starts at"): estudiar a la
  # 1 am todavía cuenta como hoy, y las cartas de mañana no salen antes de dormir. En la zona
  # horaria de Time.zone, que los controladores ponen en la de cada usuario (User#study_time_zone).
  DAY_START_HOUR = 4

  # La fecha del día de estudio al que pertenece `time` (la 1 am del martes = lunes).
  def study_date(time)
    (time.in_time_zone - DAY_START_HOUR.hours).to_date
  end

  # Cuándo empieza el día de estudio de `time` (las 4 am); termina un día después.
  def day_start(time = Time.zone.now)
    study_date(time).in_time_zone.change(hour: DAY_START_HOUR)
  end

  # Días de estudio transcurridos, como Anki: lo que cuenta es si cambió el día, no si pasaron
  # 24 h. Con la cola hasta el fin del día, una carta de "mañana" se repasa a cualquier hora de
  # mañana, y eso debe contar como un día, no como "el mismo día".
  def elapsed_days(from, to)
    [(study_date(to) - study_date(from)).to_i, 0].max
  end

  def initial_stability(rating)
    [PARAMS[rating - 1], STABILITY_MIN].max
  end

  def initial_difficulty(rating)
    PARAMS[4] - Math.exp(PARAMS[5] * (rating - 1)) + 1
  end

  def next_difficulty(difficulty, rating)
    delta = -PARAMS[6] * (rating - 3)
    damped = difficulty + (10.0 - difficulty) * delta / 9.0
    (PARAMS[7] * initial_difficulty(4) + (1 - PARAMS[7]) * damped).clamp(1.0, 10.0)
  end

  def short_term_stability(stability, rating)
    increase = Math.exp(PARAMS[17] * (rating - 3 + PARAMS[18])) * stability**-PARAMS[19]
    increase = [increase, 1.0].max if rating > 1
    [stability * increase, STABILITY_MIN].max
  end

  def next_stability(difficulty, stability, retrievability, rating)
    next_s =
      if rating == 1
        long_term = PARAMS[11] * difficulty**-PARAMS[12] * ((stability + 1)**PARAMS[13] - 1) *
                    Math.exp((1 - retrievability) * PARAMS[14])
        [long_term, stability / Math.exp(PARAMS[17] * PARAMS[18])].min
      else
        hard_penalty = rating == 2 ? PARAMS[15] : 1
        easy_bonus = rating == 4 ? PARAMS[16] : 1
        stability * (1 + Math.exp(PARAMS[8]) * (11 - difficulty) * stability**-PARAMS[9] *
                     (Math.exp((1 - retrievability) * PARAMS[10]) - 1) * hard_penalty * easy_bonus)
      end
    [next_s, STABILITY_MIN].max
  end

  # ±unos días al azar para intervalos de 3+ días (más margen cuanto más largo).
  def fuzzed(delay)
    days = (delay / 1.day).floor
    return delay if days < 2.5

    min_ivl, max_ivl = fuzz_range(days)
    [(rand * (max_ivl - min_ivl + 1) + min_ivl).round, MAXIMUM_INTERVAL].min.days
  end

  # Los días entre los que puede caer un intervalo de `days` días con fuzz:
  # 3 → 2..4, 10 → 8..12, 100 → 93..107.
  def fuzz_range(days)
    spread = 1.0 + FUZZ_RANGES.sum { |start, stop, factor| factor * [[days.to_f, stop].min - start, 0.0].max }
    max_ivl = [(days + spread).round, MAXIMUM_INTERVAL].min
    min_ivl = [[2, (days - spread).round].max, max_ivl].min
    [min_ivl, max_ivl]
  end

  # El "load balancer" de Anki (rslib/src/scheduler/states/load_balancer.rs): en vez de un día
  # al azar dentro del rango del fuzz, uno al azar PONDERADO hacia los días con menos cartas, y
  # lejos de las hermanas (otra carta del mismo término). Así el trabajo diario sale parejo.
  #   peso = (1 / cartas ese día)^2.15 × (1 / intervalo)^3 × hermanas; día vacío = 1
  # El (1/intervalo)^3 lo inclina un poco hacia antes. due_counts: { día => cartas que vencen
  # ese día }; sibling_days: días con una hermana (cada una baja el peso de ±5 días alrededor).
  # nil para intervalos de más de LOAD_BALANCE_MAX días (allí da igual): usar fuzz normal.
  LOAD_BALANCE_MAX = 90
  SIBLING_MODIFIERS = { 0 => 0.000001, 1 => 0.2, 2 => 0.4, 3 => 0.6, 4 => 0.8 }.freeze

  def balanced_days(days, due_counts, sibling_days = [])
    return if days < 2.5

    min_ivl, max_ivl = fuzz_range(days)
    return if days > LOAD_BALANCE_MAX || min_ivl > LOAD_BALANCE_MAX

    weights = (min_ivl..max_ivl).to_h do |day|
      count = due_counts.fetch(day, 0)
      next [day, 1.0] if count.zero?

      siblings = sibling_days.map { |s| SIBLING_MODIFIERS.fetch((s - day).abs, 1.0) }.reduce(1.0, :*)
      [day, (1.0 / count)**2.15 * (1.0 / day)**3 * siblings]
    end
    pick = rand * weights.values.sum
    weights.each { |day, weight| return day if (pick -= weight) <= 0 }
    max_ivl
  end
end
