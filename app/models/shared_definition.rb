# Una definición compartida con un link público, /d/:token: la buscaste para un amigo (otro par de
# idiomas que el tuyo) o la compartiste desde tu página del término. Es una copia congelada de lo
# que viste: las acepciones se fusionan y las entradas se editan, pero un link ya mandado por
# WhatsApp no debe cambiar. El link también sirve de invitación (RegistrationsController).
class SharedDefinition < ApplicationRecord
  belongs_to :user
  belongs_to :captured_term, optional: true
  belongs_to :language # el de la palabra
  belongs_to :native_language, class_name: "Language" # en el que se explica: el de quien la recibe

  has_secure_token :token
  validates :word, presence: true

  # Compartir dos veces lo mismo (misma entrada y oración) da el mismo link.
  def self.snapshot!(user:, term:, data:, word:, context:, language:, native_language:)
    context = context.presence
    existing = where(user: user, captured_term: term, context: context, native_language: native_language).first if term
    return existing if existing && existing.response_json == data

    create!(user: user, captured_term: term, word: word, context: context, language: language,
            native_language: native_language, response_json: data, summary: summary_for(data, word))
  end

  # La cabeza (dictionary/_term_head) sin veredicto ni "cuántas veces": son de quien buscó, y no
  # sabemos el nivel de quien la recibe.
  def self.summary_for(data, word)
    TermSummary.for_head(data, word, Struct.new(:fluency_level).new(nil))
               .except("recommendation", "fluency_level", "times_seen")
  end

  # ¿El link también invita a Coco (registro sin código)? Desde el 24/12 solo si quien comparte lo
  # marca, y se usa una vez (Michael). Hasta que exista esa casilla, ningún link invita.
  def invite_open?
    false
  end

  # Para la vista previa de WhatsApp (og:description): la traducción y la seña en una línea.
  def preview_text
    gloss = response_json["short_gloss"].is_a?(Hash) ? response_json["short_gloss"] : {}
    [ gloss["translation"], gloss["disambiguator"] ].compact_blank.join(" · ").presence ||
      response_json.dig("meaning", "native_language_version", "primary_meaning").to_s.truncate(160)
  end

  def term
    summary["term"].presence || word
  end

  def sharer_first_name
    user.name.to_s.split.first
  end
end
