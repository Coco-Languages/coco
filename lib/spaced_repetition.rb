
#before_create/new/[x] :set_defaults
module SpacedRepetition

  #Términos importantes:
  # q = "quality" = calidad. Qué tan fácil fue esta repetición de estudio (en base a lo que indique el estudiante). 0 (equivocado) hasta 5 (muy fácil). Aunque en teoría son 6 opciones (0, 1, 2, 3, 4, 5), le damos como máximo 4 opciones.
  # i = "interval" = intervalo. El intervalo entre la última repetición de estudio y la próxima repetición de estudio.
  # ef = "ease factor" = factor de facilidad. Empieza en "2.5", luego se va bajando/incrementando según la cantidad de veces que se equivoca/acierta al estudiarse.

  # Usando 1) el "factor de facilidad" (ef) y 2) el resultado de esta repetición de estudio (q = quality = "calidad" de este estudio), calcula el nuevo "factor de facilidad"
  def calculate_ease_factor(q)
    ease_factor + (0.1 - (5 - q) * (0.08) + (5 - q) * 0.02)
  end

  # using the ease factor, it calculates the interval, only once the correct streak is >0
  # // usando el factor de facilidad, calcula el intervalo, sólo cuando la racha de aciertos es >0
  def calculate_interval(ef)
    ef * interval
  end


  #given the item's correct streak, it calculates what intervals are possible, and therefore what Buttons will appear.
  #dado la racha de aciertos del item, calcula cuáles son los intervalos posibles, y por lo tanto qué botones aparecerán.
  def possible_next_intervals
    intervals = {wrong: 0} # wrong will always be 0 // wrong (equivocado) siempre será 0

    case self.step # Interval calculation method calculated based on the correct streak // El método de calcular el intervalo se hace en base de la racha de aciertos
    when -1
      intervals[:good] = 0.5
    when 0
      intervals[:good] = 1
      intervals[:easy] = 4 if last_guess_true
    when 1
      boost_factor = (interval > 7 ? 0.2 : 0.4)
      intervals[:hard] = ((1-boost_factor)*calculate_interval(calculate_ease_factor(2))).round
      intervals[:good] = calculate_interval(calculate_ease_factor(4)).round
      intervals[:easy] = ((1+boost_factor)*calculate_interval(calculate_ease_factor(5))).round
    else
      raise 'error - los únicos pasos que debe haber son -1, 0, 1'
    end
    intervals
  end

  def last_guess_true
    last_action_quality.eql?(nil) || last_action_quality > 0 # true / false
  end

  # given the name of the button clicked, converts it to the relevant ease quality, which will later update the ease factor.
  # dado el nombre del botón clickeado, lo convierte a la relevante calidad de facilidad, la cual luego actualizará el factor de facilidad.
  def self.int_quality(quality)
    case quality
    when 'wrong'
      0
    when 'hard'
      2
    when 'good'
      4
    when 'easy'
      5
    else
      raise 'error - should be wrong/hard/good/easy, nothing else, as of now'
    end
  end


  # takes the result of the review, and updates the card appropriately.
  # toma el resultado del repaso, y actualiza la tarjeta adecuadamente.
  def study(quality)
    integer_quality = SpacedRepetition.int_quality(quality)

    self.ease_factor = calculate_ease_factor(integer_quality)

    #TODO: days_late = DateTime.now - self.next_action_date
    self.repetitions.create(interval: self.interval, quality: integer_quality, ease: self.ease_factor)

    self.interval = possible_next_intervals[quality.to_sym]

    update_streaks(integer_quality)
    update_step(integer_quality)

    self.last_action_quality = integer_quality
    self.next_action_date = Time.zone.now + interval.days
    self.last_action_date = Time.zone.now
    self.save!
    #self.next_action_date = DateTime.now.beginning_of_day + self.interval + 5.hours # TODO: Revisar la forma de sumar el tiempo.
  end

  # Updates the streaks after studying an item // Actualiza las rachas después de estudiar un item
  # TODO: can combine the missed/correct streak counts so that it's just one column that's negative or positive, depending on the streak.
  def update_streaks(int_quality)
    if int_quality == 0 # si lo fallan... // if they miss it...
      self.repetition_streak > 0 ? (self.repetition_streak = -1) : (self.repetition_streak -= 1)
    else # If the quality is > 0... // si la calidad es > 0....
      self.repetition_streak < 0 ? (self.repetition_streak = 1) : (self.repetition_streak += 1)
    end
  end

  def update_step(integer_quality)
    if integer_quality.eql?(0) #if wrong...
      if step.eql?(-1)
        # set to -1 if wrong AND already at -1;
        self.step = -1
      elsif step.eql?(0) && last_guess_true
        # set to -1 if wrong AND at 0 AND last_guess_true (meaning it came from -1)
        self.step = -1
      elsif step.eql?(0) && !last_guess_true
        # set to 0 if wrong AND at 0 AND !last_guess_true (meaning it came from a miss; didn't come from -1)
        self.step = 0
      elsif step.eql?(1) #which implies that the last guess was true...
        # set to 0 if I got it wrong and it was at 1...
        self.step = 0
      end
    else #if right...
      if step.eql?(-1)
        # set to 0 if right AND step is at -1
        self.step = 0
      elsif step.eql?(0)
        # set to 1 if right AND step is at 0.
        self.step = 1
      elsif step.eql?(1)
        # set to 1 (keep at 1) if right and step is already at 1.
        self.step = 1
      end
    end
  end

  def times_studied
    self.repetitions.size
  end

end
