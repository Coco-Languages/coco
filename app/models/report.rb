# "Algo raro": un usuario marca una respuesta o una carta que está mal (sentido equivocado, palabra
# sin tapar, traducción rara). Es la vía principal para cazar bugs que no dan error: con dos
# usuarios, sus reportes valen más que cualquier muestreo. Se leen en /admin/busquedas.
class Report < ApplicationRecord
  SOURCES = %w[term card extension].freeze

  belongs_to :user
  belongs_to :captured_term, optional: true
  belongs_to :flashcard, optional: true
  belongs_to :ai_response, optional: true

  validates :source, inclusion: { in: SOURCES }

  scope :pending, -> { where(resolved_at: nil) }

  # Guarda lo que el usuario vio: la entrada (o la de la carta), su última respuesta y la carta.
  def self.capture!(user:, source:, note: nil, term: nil, card: nil)
    term ||= card&.captured_term
    response = term&.ai_responses&.where(question: nil)&.order(:created_at)&.last
    gloss = response&.response_json.to_h["short_gloss"].to_h
    snapshot = {
      "term" => term&.term, "form" => term&.form, "context" => term&.context, "sense_id" => term&.sense_id,
      "gloss" => gloss["translation"], "disambiguator" => gloss["disambiguator"],
      "searched_term" => response&.meta.to_h["searched_term"]
    }
    snapshot.merge!("card_type" => card.card_type, "front" => card.front, "back" => card.back, "extra" => card.extra,
                    "card_context" => card.context) if card
    create!(user: user, source: source, note: note.to_s.strip.presence, captured_term: term, flashcard: card,
            ai_response: response, snapshot: snapshot.compact)
  end
end
