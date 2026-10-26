# Carta del mazo V1. Ver coco-hq/archive/VERSION1_TASKS.md sección 4 para por qué no es un Item `memorize`.
#
# PRINCIPIO DE DISEÑO: el frente NUNCA es la palabra/frase en idioma meta. Son cartas de
# PRODUCCIÓN — el frente da la pista (definición, traducción, frase en nativo) y el estudiante
# tiene que producir la versión en idioma meta.
#
# front/back se materializan al crear, NO se derivan en vivo de ai_responses.response_json:
# así son editables a mano y no se rompen si el prompt cambia. El JSON completo sigue
# disponible vía captured_term para el "Ver más" del dorso.
class Flashcard < ApplicationRecord
  include SpacedRepetition

  belongs_to :user
  belongs_to :language
  belongs_to :captured_term, optional: true
  has_many :repetitions, class_name: 'FlashcardRepetition', dependent: :destroy

  # definition         => frente: definición en meta (+ extra['hint'] en nativo); dorso: el término
  # term_translation   => frente: la traducción al nativo ("muffled, dull"); dorso: el término
  # phrase_translation => frente: frase en nativo; dorso: la misma frase en meta
  enum :card_type, { definition: 0, term_translation: 1, phrase_translation: 2 }, prefix: :type

  validates :front, :back, presence: true

  before_create :set_srs_defaults

  # La cola del día. EL HORIZONTE ES EL FIN DEL DÍA, NO "AHORA" — mismo criterio que el mazo
  # viejo (User#cards_due_today). Es lo que hace que el día se pueda cerrar de una sentada:
  # una carta en aprendizaje reagendada a +10 minutos sigue dentro de la cola, así que salir de
  # la página y volver enseguida no la esconde. El next_action_date solo ORDENA dentro del día.
  scope :due, -> { where('next_action_date <= ?', Time.zone.now.end_of_day).order(:next_action_date) }

  # Las que ya se cerraron hoy: estudiadas hoy y agendadas más allá de hoy (o sea, graduadas
  # fuera de la cola). `due` y `finished_today` son disjuntas, así que due + finished es el
  # total del día y no se mueve mientras estudias — el contador no baila.
  scope :finished_today, lambda {
    where('last_action_date >= ? AND next_action_date > ?',
          Time.zone.now.beginning_of_day, Time.zone.now.end_of_day)
  }

  # El módulo compartido agenda 0.5 días para el step -1, que es el ladder de Item. Aquí las
  # learning steps son de sesión: una carta sin graduar vuelve en minutos, no en medio día.
  # Seguro: en step -1 y 0 el siguiente intervalo está hardcodeado (0.5 y 1), no se calcula a
  # partir de `interval` — eso solo pasa desde step 1. Tocar next_action_date no descuadra nada.
  LEARNING_STEP = 10.minutes

  def study(quality)
    super
    update!(next_action_date: LEARNING_STEP.from_now) if step < 1
  end

  # Qué botones mostrar y a cuánto empuja cada uno — lo mismo que el mazo viejo mandaba como
  # `study_buttons`. El juego de botones cambia con el step (en step -1 solo hay Mal y Bien;
  # `easy` solo aparece en step 0 si la anterior se acertó), así que la UI pinta lo que venga.
  #
  # OJO: no basta con devolver possible_next_intervals. Ese intervalo es el del módulo
  # compartido, pero si la carta queda sin graduar nuestro #study lo pisa con LEARNING_STEP.
  # Se simula el cambio de step sobre una COPIA para anunciar el tiempo real, no el teórico.
  def study_buttons
    possible_next_intervals.each_with_object({}) do |(quality, days), acc|
      preview = dup
      preview.update_step(SpacedRepetition.int_quality(quality.to_s))
      acc[quality] = preview.step < 1 ? human_learning_step : human_days(days)
    end
  end

  private

  def human_learning_step
    I18n.t('intervals.minutes', count: (LEARNING_STEP / 60).to_i)
  end

  def human_days(days)
    days = days.to_f
    return human_learning_step if days.zero?
    return I18n.t('intervals.hours', count: (days * 24).round) if days < 1
    return I18n.t('intervals.days', count: days.round) if days < 30
    return I18n.t('intervals.months', count: (days / 30).round) if days < 365

    I18n.t('intervals.years', count: (days / 365).round(1))
  end

  # Mismos valores de arranque que Item#set_defaults, con una diferencia: solo rellena lo que
  # venga vacío. Item los pisa siempre, así que no se puede crear un Item con estado SRS ya
  # avanzado (importar un mazo, sembrar datos de prueba). Aquí sí.
  def set_srs_defaults
    self.next_action_date ||= Time.zone.now
    self.ease_factor ||= 2.5
    self.step ||= -1
    self.interval ||= 0
    self.repetition_streak ||= 0
  end
end
