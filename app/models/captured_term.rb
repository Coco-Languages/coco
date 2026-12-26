# Una entrada de TU lista: lo que buscaste, por usuario e idioma meta. term = el lema ("correr"),
# form = la forma que viste ("corriste"); apunta a la acepción del diccionario (sense) cuando la
# hay. Cada búsqueda que cae en ella deja una AiResponse (times_seen). Estados: captured →
# on_list → learned (con carta), o discarded.
class CapturedTerm < ApplicationRecord
  # translation = gloss corto listo para mostrar (ej. en la lista priorizada) sin tener que
  # parsear ai_responses: el AI Dictionary escribe aquí su definición de una línea. La respuesta rica completa
  # (definición en ambos idiomas, ejemplos, gramática) vive en ai_responses.response_json.
  #
  # Dos "contextos" distintos, no redundantes:
  #   context          = la oración literal donde apareció el término (alimenta al AI)
  #   context_url      = de qué sitio salió: solo el dominio (Sense.public_origin), nil si es privado
  belongs_to :user
  belongs_to :language # el idioma META de la búsqueda, no el del término
  # la acepción del diccionario de Coco (nil: búsquedas "¿cómo digo?" y entradas viejas)
  belongs_to :sense, optional: true
  has_many :ai_responses, dependent: :destroy
  # nullify: si se borra la entrada de la lista, la carta sobrevive (pierde el "Ver más")
  has_many :flashcards, dependent: :nullify

  normalizes :context_url, with: ->(url) { Sense.public_origin(url) }

  # captured = se buscó/capturó pero no se ha decidido nada; on_list = en la lista de cosas por aprender;
  # learned = ya se procesó (ej. se convirtió en flashcard); discarded = se decidió no aprenderlo.
  enum :state, { captured: 0, on_list: 1, learned: 2, discarded: 3 }, prefix: :state

  # Qué se aprende: qué significa, o cómo se dice. El mismo texto en los dos ("pie") son dos entradas.
  enum :kind, { meaning: 0, how_to_say: 1 }, prefix: :kind

  # El de una respuesta: lo que detectó la IA, no la pestaña (se busca mucho en la equivocada).
  def self.kind_of(answer)
    DictionaryAnswer.new(answer).native? ? :how_to_say : :meaning
  end

  # Lo que AiResponse#answer lee de cada entrada: precargado, una lista no hace consultas por fila.
  WITH_SENSE = [ { sense: %i[lemma translations] } ].freeze
  WITH_ANSWERS = [ :ai_responses, *WITH_SENSE ].freeze

  # Banda de número bajo = más frecuente = primero: los huecos más básicos del mapa arriba.
  # priority_score queda solo como desempate para las entradas viejas sin banda.
  scope :prioritized_list, lambda {
    state_on_list.includes(WITH_ANSWERS)
                 .order(Arel.sql("frequency_level ASC NULLS LAST, priority_score DESC NULLS LAST, created_at DESC"))
  }

  # Una entrada ya aprendida (tiene carta) no vuelve a la lista: con la deduplicación, volver a
  # buscar algo que ya está en tu mazo devuelve esa misma entrada. listed_at guarda la primera vez
  # (Entender y la racha del inicio, DailyActivity): volver a guardarla no la cuenta otra vez.
  def add_to_list!
    update!(state: :on_list, listed_at: listed_at || Time.current) unless state_learned?
  end

  # Las bloquea y las lee de nuevo, siempre por id: así dos operaciones que juntan entradas (Sense#merge_into!,
  # SenseRejection) nunca se esperan una a la otra, y una nota que se guardó un instante antes no se pierde. Dentro
  # de una transacción, antes de tocar otras filas.
  def self.lock_in_order!
    order(:id).lock.to_a
  end

  # Lo que quien aprende puso en otra entrada suya que va a desaparecer: su nota (las dos, si las dos tienen),
  # el día que la guardó en su lista (el primero: de ahí sale la racha, DailyActivity) y sus reportes. Con las
  # dos ya bloqueadas (lock_in_order!).
  def keep_from!(other)
    update!(note: [ note, other.note ].compact_blank.uniq.join("\n\n").presence, listed_at: [ listed_at, other.listed_at ].compact.min)
    Report.where(captured_term: other).update_all(captured_term_id: id)
  end

  # Cambia la nota desde un formulario que la enseñó como `was`. Sin tocarla, no cambia nada: la entrada pudo
  # ganar otra mientras tanto (una fusión, otra pestaña). Si la tocaste y además cambió por otro lado, se
  # quedan las dos. was nil = no se sabe (una extensión de antes, que solo la manda si la editas): se reemplaza.
  # Devuelve la entrada donde quedó: si una fusión la juntó con otra mientras esperaba, la que sigue viva.
  def edit_note!(text, was: nil)
    text, was = [ text, was ].map { |note| note&.to_s&.gsub(/\r\n?/, "\n")&.strip }
    return self if text == was

    with_lock do
      now = note.to_s.gsub(/\r\n?/, "\n").strip
      text = [ now, text ].compact_blank.uniq.join("\n\n") unless was.nil? || now == was
      update!(note: text.presence)
    end
    self
  rescue ActiveRecord::RecordNotFound
    survivor = user.captured_terms.find_surviving(id) or raise
    survivor.edit_note!(text, was: was)
  end

  # Sus búsquedas, de la primera a la última (AiResponse.searches). En Ruby: suelen venir precargadas.
  def searches
    ai_responses.select(&:search?).sort_by { |response| [ response.created_at, response.id ] }
  end

  # La búsqueda de la que se está hablando: la de `response_id`. Sin él (la lista, una extensión vieja), la
  # primera que sirva (DictionaryAnswer: de antes quedó alguna vacía). Con uno que ya no está (se rechazó en otra pestaña), nil: nunca otra en su lugar.
  def search_response(response_id = nil)
    return searches.find { |response| response.id == response_id.to_i } if response_id.present?

    searches.find { |response| DictionaryAnswer.new(response.answer).usable? } || searches.first
  end

  # Lo que dice el diccionario de su acepción, sin nada de ninguna búsqueda. nil si no tiene acepción.
  def sense_answer
    sense&.data_for(term, user.native_language)
  end

  # Por id, también si una fusión (Sense#merge_into!) juntó esa entrada con otra mientras la pantalla o el
  # popover seguían abiertos con el id viejo. Se llama sobre las entradas de alguien: user_language.captured_terms.
  def self.find_surviving(id)
    found = find_by(id: id)
    until found
      id = Sense.where("jsonb_exists(merge_meta->'folded_terms', ?)", id.to_s).pick(Arel.sql("merge_meta->'folded_terms'"))&.fetch(id.to_s)
      return nil if id.nil?

      found = find_by(id: id)
    end
    found
  end
end
