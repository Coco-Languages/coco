# La palabra base o la locución canónica de un idioma: "correr", "ir", "echar de menos". Las
# acepciones cuelgan del lema y las formas ("corriste", "fui") llegan a él por `inflections`.
# Formas y acepciones solo se relacionan a través del lema. Diseño:
# coco-hq/docs/diccionario-por-acepciones.md › "ligar las formas a su palabra base".
class Lemma < ApplicationRecord
  belongs_to :language
  has_many :inflections, dependent: :delete_all
  has_many :senses, dependent: :restrict_with_exception

  def self.key_for(text)
    CaptureSearch.normalized_term(text).downcase
  end

  def self.for!(language, text)
    text = CaptureSearch.normalized_term(text)
    create_or_find_by!(language: language, key: text.downcase) { |lemma| lemma.text = text }
  end

  # Los lemas posibles de lo que se buscó: los de la lista de formas ("fui" → ir, ser), más la
  # forma misma como lema ("como" → comer y como; "vino" → venir y vino), más las locuciones que
  # contienen alguno como palabra completa ("echo" → echar → "echar de menos").
  def self.possible_for(word, language:)
    key = key_for(word)
    return none if key.blank?

    direct = where(language: language).where(id: Inflection.where(language: language, form: key).select(:lemma_id))
                                      .or(where(language: language, key: key))
    words = ([ key ] + direct.pluck(:key)).uniq
    # cada signo se escapa (en las regex de Postgres, \ + no alfanumérico = literal)
    alternatives = words.map { |w| w.gsub(/[^\p{L}\p{N}\s]/) { |char| "\\#{char}" } }.join("|")
    direct.or(where(language: language).where("lemmas.key LIKE '% %'")
                                       .where("lemmas.key ~ ?", "(^|[^[:alnum:]_])(#{alternatives})([^[:alnum:]_]|$)"))
  end

  def locution?
    key.include?(" ")
  end
end
