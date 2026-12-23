require "strscan"

# Algo que se consume o se produce en un idioma (Michael, 23/12/2026: Coco es multimedia, así que no
# es solo "Leer"). Hoy, un texto pegado en Consumir (una letra, un artículo, un chat); más adelante, la
# transcripción o los subtítulos de un audio o video, que cuelgan de aquí. Es compartible: la relación
# de cada persona con él (está en su biblioteca, lo consume o lo produjo) va en UserContent, así que tu
# output puede ser el input de otro sin copiar el texto. Se muestra con cada palabra tocable (abre su
# entrada con su oración ya puesta) y con las que ya están en tu mazo marcadas, sin IA.
class Content < ApplicationRecord
  MAX_LENGTH = 20_000 # una letra larga o un artículo; un libro no
  TITLE_WORDS = 6

  belongs_to :language # el idioma del contenido (el que se aprende con él)
  belongs_to :added_by, class_name: "User", optional: true # quien lo subió, no su autor; nil si se borró esa cuenta
  has_many :user_contents, dependent: :destroy
  has_many :ai_responses, dependent: :nullify
  has_many :flashcards, dependent: :nullify

  validates :body, presence: true, length: { maximum: MAX_LENGTH }
  validates :title, presence: true

  before_validation :title_from_body
  # lo que `user` consume (input) en ese idioma, lo último que agregó primero: Consumir y «Sigue explorando»
  scope :inputs_of, lambda { |user, language_id|
    joins(:user_contents).where(user_contents: { user_id: user.id, kind: "input" }, language_id: language_id)
                         .order("user_contents.created_at DESC")
  }

  normalizes :body, with: ->(body) { body.strip } # también en find_by: el mismo texto se encuentra

  # El texto en párrafos; cada párrafo, en piezas [tipo, texto, oración]: :word para lo que se toca
  # (letras y números, con apóstrofo o guion por dentro: "don't", "bien-estar") y :gap para lo demás.
  # "oración" es el índice de la oración de la palabra (#sentence): el enlace lleva el índice, no la
  # oración (revisión de Michael a coco#90: repetirla en cada enlace pesaba megas y dejaba chats en el
  # historial). Lo que no cae en ninguna oración ("…" al empezar) queda como :gap, así que las piezas
  # de un párrafo vuelven a armar la línea entera.
  WORD = /[\p{L}\p{N}]+(?:['’\-][\p{L}\p{N}]+)*/
  SENTENCE = /[^.!?…\n]+[.!?…]*["”»')\]]*/

  def paragraphs
    @paragraphs ||= begin
      @sentences = []
      body.to_s.split(/\r?\n/).map do |line|
        scanner = StringScanner.new(line)
        pieces = []
        until scanner.eos?
          if (sentence = scanner.scan(SENTENCE))
            index = @sentences.size
            @sentences << sentence.strip
            sentence.split(/(#{WORD})/).reject(&:empty?).each { |piece| pieces << [ piece.match?(/\A#{WORD}\z/) ? :word : :gap, piece, index ] }
          else
            pieces << [ :gap, scanner.getch, nil ]
          end
        end
        pieces
      end
    end
  end

  # Un pedazo para asomarse («Sigue explorando»): el texto en una línea, sin el título si el título salió
  # de sus primeras palabras.
  def excerpt(length = 160)
    text = body.to_s.squish
    auto_title = title.to_s.delete_suffix("…")
    text = text.delete_prefix(auto_title).sub(/\A[\s.,;:!?…-]+/, "") if auto_title.present? && text.start_with?(auto_title) && text.length > auto_title.length
    text.truncate(length, separator: " ", omission: "…")
  end

  # La oración número `index` (la que se manda como contexto a la búsqueda), o nil.
  def sentence(index)
    paragraphs
    index = Integer(index, exception: false)
    @sentences[index] if index && index >= 0
  end

  # Las palabras del texto que ya están en el mazo de `user` (una entrada de su lista con carta), sin IA:
  # la forma tal cual o cualquiera de sus lemas (inflections: "corriste" → correr). Devuelve el conjunto
  # de claves (Lemma.key_for) de las formas del texto que cuentan como sabidas.
  def deck_forms(user)
    forms = body.to_s.scan(WORD).map { |w| Lemma.key_for(w) }.uniq
    return Set.new if forms.empty?

    in_deck = CapturedTerm.where(user_id: user.id, language_id: language_id).joins(:flashcards).distinct
                          .pluck(:term).map { |term| Lemma.key_for(term) }.to_set
    return Set.new if in_deck.empty?

    lemmas_by_form = Inflection.where(language_id: language_id, form: forms).joins(:lemma)
                               .pluck(:form, "lemmas.key").group_by(&:first)
    forms.select { |form| in_deck.include?(form) || Array(lemmas_by_form[form]).any? { |_, key| in_deck.include?(key) } }.to_set
  end

  private

  def title_from_body
    return if title.present?

    words = body.to_s.lines.map(&:squish).find(&:present?).to_s.split(" ") # la primera línea con algo
    self.title = words.first(TITLE_WORDS).join(" ").truncate(80) + (words.size > TITLE_WORDS ? "…" : "")
  end
end
