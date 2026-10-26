class User < ApplicationRecord
  has_secure_password

  has_many :user_languages, dependent: :destroy
  has_many :captured_terms, dependent: :destroy
  has_many :flashcards, dependent: :destroy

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
end
