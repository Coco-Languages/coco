# Un idioma de un usuario: el nativo o uno que estudia, con su nivel. Es configuración, no permisos.
#
# La lista y el mazo cuelgan de usuario + idioma (no de esta fila), pero se leen desde aquí:
# `user_language.captured_terms` es "mis capturas en este idioma", y crear por la asociación
# llena user_id y language_id solos.
class UserLanguage < ApplicationRecord
  belongs_to :user
  belongs_to :language

  has_many :captured_terms, ->(ul) { where(user_id: ul.user_id) }, primary_key: :language_id, foreign_key: :language_id
  has_many :flashcards, ->(ul) { where(user_id: ul.user_id) }, primary_key: :language_id, foreign_key: :language_id

  validates :fluency_level, inclusion: { in: 1..10 }, allow_nil: true

  delegate :name, :display_name, to: :language
end
