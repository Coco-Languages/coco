# «¿Cómo digo?»: tu oración con sus erratas corregidas («Put it their to jog your memory» → «there»;
# Michael, 29/12/2026: la carta 108 guardó la errata de frente). La corrige la misma llamada que traduce
# (AiDictionary, corrected_sentence: "" = nada que corregir), sin otra llamada ni espera.
#
# La carta usa la corregida (frente y oración: FlashcardCandidates, Flashcard#source_response=), y donde
# ves tu oración sale tal como la escribiste, con una línea debajo: «Corregido: their → there». Así nada
# cambia sin que lo veas.
#
# Solo se aceptan arreglos pequeños: si la IA reescribió la oración en vez de corregirla (más de
# MAX_CHANGES tramos, o más de un tercio de sus palabras), se queda la tuya. Solo en «¿cómo digo?»:
# en «¿qué significa?» la oración es de otro y no se toca.
class SentenceFix
  MAX_CHANGES = 3

  attr_reader :original, :changes

  # sentence: la oración de la búsqueda (meta["context_sentence"]); answer: la respuesta o su cabeza
  def initialize(sentence, answer)
    @original = sentence.to_s.strip
    corrected = answer.to_h["corrected_sentence"].to_s.strip if answer.to_h["detected_case"] == "native_language"
    @changes = []
    return if @original.empty? || corrected.blank?

    words = @original.split
    hunks = self.class.hunks(words, corrected.split)
    return if hunks.empty? || rewritten?(hunks, words.size)

    @corrected = corrected
    @changes = hunks.map { |hunk| self.class.shown(hunk, words) }
  end

  # La oración para la carta: la corregida, o la tuya si no había nada que corregir
  def sentence
    @corrected || @original
  end

  def fixed?
    @corrected.present?
  end

  # «their → there, could of → could have»
  def summary
    changes.map { |change| "#{change["from"]} → #{change["to"]}" }.join(", ")
  end

  # Para la API de la extensión: nil si no se corrigió nada
  def as_json(*)
    { "sentence" => sentence, "changes" => changes } if fixed?
  end

  # Los tramos que cambian de una lista de palabras a otra, por la subsecuencia común más larga:
  # [{at: índice en `from`, from: [palabras que salen], to: [palabras que entran]}, ...]
  def self.hunks(from, to)
    lengths = Array.new(from.size + 1) { Array.new(to.size + 1, 0) }
    (from.size - 1).downto(0) do |i|
      (to.size - 1).downto(0) do |j|
        lengths[i][j] = from[i] == to[j] ? lengths[i + 1][j + 1] + 1 : [ lengths[i + 1][j], lengths[i][j + 1] ].max
      end
    end

    hunks = []
    i = j = 0
    current = nil
    while i < from.size || j < to.size
      if i < from.size && j < to.size && from[i] == to[j]
        hunks << current if current
        current = nil
        i += 1
        j += 1
        next
      end

      current ||= { at: [ i, j ], from: [], to: [] }
      if j < to.size && (i == from.size || lengths[i][j + 1] >= lengths[i + 1][j])
        current[:to] << to[j]
        j += 1
      else
        current[:from] << from[i]
        i += 1
      end
    end
    hunks << current if current
    hunks.each { |hunk| hunk[:at] = hunk[:at].first }
  end

  # Un tramo como se enseña. Si solo agrega o solo quita palabras, lleva la de al lado para que se
  # entienda dónde: «went store» → «went to the store» es «went → went to the».
  def self.shown(hunk, words)
    removed, added = hunk[:from], hunk[:to]
    if removed.empty? || added.empty?
      before = words[hunk[:at] - 1] if hunk[:at].positive?
      after = words[hunk[:at] + removed.size]
      if before
        removed, added = [ before, *removed ], [ before, *added ]
      elsif after
        removed, added = [ *removed, after ], [ *added, after ]
      end
    end
    { "from" => removed.join(" "), "to" => added.join(" ") }
  end

  private

  # La IA reescribió en vez de corregir: demasiados tramos o demasiadas palabras tocadas
  def rewritten?(hunks, words)
    touched = hunks.sum { |hunk| [ hunk[:from].size, hunk[:to].size ].max }
    hunks.size > MAX_CHANGES || touched > [ 2, words / 3 ].max
  end
end
