# El avance de hoy y la racha del inicio (Michael, 20/12/2026, coco-hq decisions.md):
# - Entender: palabras distintas que llegaron hoy a tu lista o a tu mazo, en el idioma que estudias.
#   Una palabra que guardaste y a la que además le hiciste carta hoy cuenta una vez; pasar a tu mazo
#   una que ya estaba en tu lista (de otro día) cuenta hoy. Una carta propia sin palabra cuenta sola.
# - La racha premia la constancia, no la meta: cuenta cualquier día con algo de aprendizaje
#   (guardar en la lista, hacer una carta, repasar una carta, agregar un contenido en Consumir), en cualquier idioma.
# Los días son días de estudio (empiezan a las 4 am en tu zona, Fsrs.study_date), como el repaso.
class DailyActivity
  DEFAULT_NEW_WORDS_GOAL = 7

  attr_reader :user, :user_language, :today

  def initialize(user, user_language, now: Time.zone.now)
    @user = user
    @user_language = user_language
    @now = now
    @today = Fsrs.study_date(now)
  end

  # Meta de palabras nuevas al día (Consumir); habrá otras metas (minutos, palabras escritas)
  def new_words_goal
    user.daily_new_words_goal || DEFAULT_NEW_WORDS_GOAL
  end

  def new_words_count
    @new_words_count ||= begin
      since = Fsrs.day_start(@now)
      listed = user_language.captured_terms.where(listed_at: since..).pluck(:id)
      carded = user_language.flashcards.where.not(captured_term_id: nil).group(:captured_term_id)
                            .having("MIN(flashcards.created_at) >= ?", since).pluck(:captured_term_id)
      own = user_language.flashcards.where(captured_term_id: nil, created_at: since..).count
      (listed | carded).size + own
    end
  end

  # Días seguidos con actividad hasta hoy. Si hoy aún no hay nada, la racha de ayer sigue viva.
  def streak
    @streak ||= begin
      day = active_today? ? today : today - 1
      count = 0
      while active_days.include?(day)
        count += 1
        day -= 1
      end
      count
    end
  end

  # La semana de estudio de hoy, de lunes a domingo: [{ date:, done:, today: }]
  def week
    monday = today.beginning_of_week(:monday)
    (0..6).map do |i|
      date = monday + i
      { date: date, done: active_days.include?(date), today: date == today }
    end
  end

  def active_today?
    active_days.include?(today)
  end

  private

  def active_days
    @active_days ||= begin
      sources = activity_sources.map { |relation, column| relation.select(Arel.sql("#{study_date_sql(column)} AS d")).to_sql }
      sql = "SELECT DISTINCT d FROM (#{sources.join(' UNION ')}) days WHERE d <= #{ActiveRecord::Base.connection.quote(today)}"
      ActiveRecord::Base.connection.select_values(sql).map(&:to_date).to_set
    end
  end

  # Lo que cuenta como un día de aprendizaje: la relación y su columna de fecha
  def activity_sources
    [
      [CapturedTerm.where(user_id: user.id).where.not(listed_at: nil), "captured_terms.listed_at"],
      [Flashcard.where(user_id: user.id), "flashcards.created_at"],
      [FlashcardRepetition.joins(:flashcard).where(flashcards: { user_id: user.id }), "flashcard_repetitions.created_at"],
      [UserContent.where(user_id: user.id), "user_contents.created_at"]
    ]
  end

  # El día de estudio de una columna (UTC en la base) en la zona del usuario, como Fsrs.study_date
  def study_date_sql(column)
    zone = ActiveRecord::Base.connection.quote(Time.zone.tzinfo.name)
    "((#{column} AT TIME ZONE 'UTC') AT TIME ZONE #{zone} - interval '#{Fsrs::DAY_START_HOUR} hours')::date"
  end
end
