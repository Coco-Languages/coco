class User < ApplicationRecord
  has_secure_password

  has_many :user_languages, dependent: :destroy
  has_many :captured_terms, dependent: :destroy
  has_many :flashcards, dependent: :destroy

  # Quien puede abrir /admin: los correos de ADMIN_EMAILS (separados por comas); sin ella, nadie.
  def admin?
    ENV["ADMIN_EMAILS"].to_s.split(",").map { |e| e.strip.downcase }.include?(email.to_s.downcase)
  end
  has_many :reports, dependent: :destroy
  has_many :user_contents, dependent: :destroy # tu biblioteca de Consumir (y Comunicarte); un contenido que ya no tiene nadie se borra
  has_many :contents, through: :user_contents
  # borrar la cuenta borra los links que compartió y sus invitaciones (página de privacidad)
  has_many :shared_definitions, dependent: :destroy
  has_many :invitations, foreign_key: :created_by_id, dependent: :destroy

  normalizes :email, with: ->(email) { email.strip.downcase }
  validates :email, presence: true, uniqueness: true
  validates :password, length: { minimum: 8 }, allow_nil: true

  def native_language
    user_languages.find(&:native)&.language
  end

  # Los idiomas que estudia (todo menos el nativo)
  def study_languages
    user_languages.reject(&:native)
  end

  # Con el que abre la app: el marcado como activo, o el primero que estudia.
  def active_language
    study_languages.find(&:active) || study_languages.first
  end

  # La zona en la que corre su día de estudio (la del navegador, que manda la cookie `tz`).
  def study_time_zone
    ActiveSupport::TimeZone[time_zone.to_s] || Time.zone_default
  end

  # Retención real del SRS: de los repasos de cartas ya graduadas (estado review ANTES del
  # repaso), qué parte acertaste, frente a lo que FSRS predecía. Si predice 0.90 y aciertas
  # 0.80, los parámetros por defecto no te quedan: toca optimizarlos. Para bin/prod-console:
  #   User.find_by(email: "...").retention
  #   user.retention(language: "es", since: 30.days.ago)
  def retention(language: nil, since: nil)
    all = FlashcardRepetition.joins(:flashcard).where(flashcards: { user_id: id })
    all = all.where(flashcards: { language_id: Language.find_by!(code: language).id }) if language
    all = all.where(created_at: since..) if since
    graduated = all.before_review
    passed = graduated.where("quality > 1").count
    first = all.minimum(:created_at)
    days = first ? Fsrs.elapsed_days(since || first, Time.zone.now) + 1 : 0

    {
      graduated_reviews: graduated.count,
      passed: passed,
      retention: graduated.any? ? passed.fdiv(graduated.count).round(3) : nil,
      predicted: graduated.average(:retrievability)&.to_f&.round(3),
      target: Fsrs::DESIRED_RETENTION,
      reviews: all.count,
      reviews_per_day: days.positive? ? all.count.fdiv(days).round(1) : nil
    }
  end
end
