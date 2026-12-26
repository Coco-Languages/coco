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

  # Guarda lo que el usuario vio: la entrada (o la de la carta), la respuesta y la carta. response_id = la que
  # tenía delante (CapturedTerm#search_response); en una carta, la suya. Si ya no está (se rechazó en otra
  # pestaña), queda anotado cuál era y nada más: ni otra respuesta ni la oración de la entrada en su lugar.
  def self.capture!(user:, source:, note: nil, term: nil, card: nil, response_id: nil)
    term ||= card&.captured_term
    response = card ? card.ai_response : term&.search_response(response_id)
    gloss = response&.answer.to_h["short_gloss"].to_h
    context = response ? response.meta.to_h["context_sentence"] : (term&.context if card.nil? && response_id.blank?)
    snapshot = {
      "term" => term&.term, "form" => term&.form, "context" => context, "sense_id" => term&.sense_id,
      "gloss" => gloss["translation"], "disambiguator" => gloss["disambiguator"],
      "searched_term" => response&.meta.to_h["searched_term"], "gone_response_id" => (response_id if response.nil?).presence
    }
    snapshot.merge!("card_type" => card.card_type, "front" => card.front, "back" => card.back, "extra" => card.extra,
                    "card_context" => card.context) if card
    create!(user: user, source: source, note: note.to_s.strip.presence, captured_term: term, flashcard: card,
            ai_response: response, snapshot: snapshot.compact)
  end
end
