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
  # contienen alguno como palabra completa ("echo" → echar → "echar de menos"), pero solo si sus
  # otras palabras también están en la oración: "de" en "la casa de mi madre" no trae "echar de
  # menos", y en "te echo de menos" sí. Si se escapa una, la llamada completa dice el lema y el
  # selector tardío la encuentra igual (CaptureSearch#settle_sense).
  def self.possible_for(word, language:, context: nil)
    key = key_for(word)
    return none if key.blank?

    direct = where(language: language).where(id: Inflection.where(language: language, form: key).select(:lemma_id))
                                      .or(where(language: language, key: key))
    words = ([ key ] + direct.pluck(:key)).uniq
    # cada signo se escapa (en las regex de Postgres, \ + no alfanumérico = literal)
    alternatives = words.map { |w| w.gsub(/[^\p{L}\p{N}\s]/) { |char| "\\#{char}" } }.join("|")
    locutions = where(language: language).where("lemmas.key LIKE '% %'")
                                         .where("lemmas.key ~ ?", "(^|[^[:alnum:]_])(#{alternatives})([^[:alnum:]_]|$)")
    present = words_in("#{word} #{context}", language)
    fitting = locutions.pluck(:id, :key).select { |_, k| words_of(k).all? { |w| present.include?(w) || present.include?(w.delete_suffix("se")) } }
    direct.or(where(id: fitting.map(&:first)))
  end

  def self.words_of(text)
    text.to_s.downcase.scan(/[\p{L}\p{N}]+/)
  end

  # Las palabras del texto y sus lemas: "te echo de menos" → te, echo, echar, de, menos...
  # (un verbo pronominal de una locución, "darse cuenta", vale también sin el "se": "me di cuenta")
  def self.words_in(text, language)
    tokens = words_of(text).uniq
    tokens + where(id: Inflection.where(language: language, form: tokens).select(:lemma_id)).pluck(:key)
  end

  def locution?
    key.include?(" ")
  end
end
