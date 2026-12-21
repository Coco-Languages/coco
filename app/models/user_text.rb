# Un texto que el usuario pegó para leerlo (Leer, coco-hq docs/mvp.md): una letra, un artículo, un
# chat. Se muestra con cada palabra tocable (abre su entrada con su oración ya puesta) y con las que
# ya están en tu mazo marcadas, sin IA. `kind` "write" queda para Escribir.
class UserText < ApplicationRecord
  self.table_name = "texts" # "Text" choca con ActionView::Template::Text en las vistas

  KINDS = %w[read write].freeze
  MAX_LENGTH = 20_000 # una letra larga o un artículo; un libro no
  TITLE_WORDS = 6

  belongs_to :user
  belongs_to :language # el idioma META

  validates :kind, inclusion: { in: KINDS }
  validates :body, presence: true, length: { maximum: MAX_LENGTH }
  validates :title, presence: true

  before_validation :title_from_body
  normalizes :body, with: ->(body) { body.strip } # también en find_by: el mismo texto se encuentra

  scope :recent, -> { order(created_at: :desc) }

  # El texto en párrafos; cada párrafo, en piezas [tipo, texto, oración]: :word para lo que se toca
  # (letras y números, con apóstrofo o guion por dentro: "don't", "bien-estar") y :gap para lo demás.
  # La oración de cada palabra es la que se manda como contexto a la búsqueda.
  WORD = /[\p{L}\p{N}]+(?:['’\-][\p{L}\p{N}]+)*/
  SENTENCE = /[^.!?…\n]+[.!?…]*["”»')\]]*/

  def paragraphs
    body.to_s.split(/\r?\n/).map do |line|
      line.scan(SENTENCE).flat_map do |sentence|
        context = sentence.strip
        sentence.split(/(#{WORD})/).reject(&:empty?).map { |piece| [piece.match?(/\A#{WORD}\z/) ? :word : :gap, piece, context] }
      end.then { |pieces| pieces.empty? && line.present? ? [[:gap, line, nil]] : pieces }
    end
  end

  # Las palabras del texto que ya están en tu mazo (una entrada de tu lista con carta), sin IA: la
  # forma tal cual o cualquiera de sus lemas (inflections: "corriste" → correr). Devuelve el conjunto
  # de claves (Lemma.key_for) de las formas del texto que cuentan como sabidas.
  def deck_forms
    forms = body.to_s.scan(WORD).map { |w| Lemma.key_for(w) }.uniq
    return Set.new if forms.empty?

    in_deck = CapturedTerm.where(user_id: user_id, language_id: language_id).joins(:flashcards).distinct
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
