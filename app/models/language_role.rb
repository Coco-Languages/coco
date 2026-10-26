# La unión entre un User y un Language. Toda la V1 (lista, mazo) cuelga de aquí.
class LanguageRole < ApplicationRecord
  belongs_to :user
  belongs_to :language
  has_many :captured_terms, dependent: :destroy
  has_many :flashcards, dependent: :destroy
end
