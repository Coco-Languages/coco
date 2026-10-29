# Forma → lema ("corriste" → correr). Una forma puede tener varios lemas ("fui" → ir y ser).
# source: "list" (sembrada de lemmatization-lists, ver LemmaList) o "ai" (la dijo el AI Dictionary).
class Inflection < ApplicationRecord
  belongs_to :language
  belongs_to :lemma

  # Aprende el par forma → lema que dijo la IA. Si ya estaba, no pasa nada.
  def self.learn!(form, lemma)
    key = Lemma.key_for(form)
    return if key.blank? || key == lemma.key

    create_or_find_by!(language_id: lemma.language_id, form: key, lemma: lemma) { |inflection| inflection.source = "ai" }
  end
end
