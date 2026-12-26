# Una definición compartida con un link público, /d/:token: la consultaste para un amigo, sin
# que quedara en tu recorrido (DictionaryLookup, no CaptureSearch). Es una copia congelada de lo
# que viste: las acepciones se fusionan y las entradas se editan, pero un link ya mandado por
# WhatsApp no debe cambiar. El link no invita a Coco: la invitación es aparte (Invitation, ?i=).
class SharedDefinition < ApplicationRecord
  belongs_to :user
  # reservado para compartir desde una entrada tuya (BACKLOG); consultar para un amigo no crea entrada
  belongs_to :captured_term, optional: true
  belongs_to :ai_response, optional: true # la consulta que la produjo: modelo, prompt, de dónde salió
  belongs_to :sense, optional: true # la de ese momento, aunque luego se fusione
  belongs_to :language # el de la palabra
  belongs_to :native_language, class_name: "Language" # en el que se explica: el de quien la recibe

  has_many :invitations, dependent: :nullify
  has_many :feedbacks, class_name: "SharedDefinitionFeedback", dependent: :delete_all

  has_secure_token :token
  validates :word, presence: true

  # answer: DictionaryLookup::Answer. Compartir dos veces lo mismo da el mismo link.
  def self.snapshot!(user:, answer:, word:, context:, language:, native_language:)
    same = { user: user, word: word, context: context.presence, language: language, native_language: native_language }
    existing = where(same).order(:id).last
    # el mismo texto, o la misma consulta (un re-clic) aunque el JSON venga rearmado de la acepción. Si la
    # definición, o lo que decía de esta oración, se corrigió después, un link nuevo: el ya mandado no cambia
    return existing if existing && (existing.response_json == answer.data ||
                                    (existing.ai_response_id == answer.response.id && same_definition?(existing.response_json, answer.data)))

    create!(same.merge(ai_response: answer.response, sense: answer.sense, response_json: answer.data,
                       summary: summary_for(answer.data, word)))
  end

  def self.same_definition?(one, other)
    Sense.target_part(one) == Sense.target_part(other) && Sense.native_part(one) == Sense.native_part(other) &&
      encounter_part(one) == encounter_part(other)
  end

  # Sin unidad vale el lema: la respuesta armada de una acepción lo pone, la recién generada no siempre.
  def self.encounter_part(answer)
    AiResponse.encounter_fields(answer.merge("analyzed_unit" => answer["analyzed_unit"].presence || answer["lemma"])).compact_blank
  end

  # La cabeza (dictionary/_term_head) sin veredicto ni "cuántas veces": son de quien buscó, y no
  # sabemos el nivel de quien la recibe.
  def self.summary_for(data, word)
    TermSummary.for_head(data, word, Struct.new(:fluency_level).new(nil))
               .except("recommendation", "fluency_level", "times_seen")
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
