# «Tu mapa del idioma» (el mapa de puntos de Paco, coco-hq/design/exports/2026-12-21/home.zip, Mapa y
# Main › "Tu nivel"): las palabras de un idioma por bandas de frecuencia (DictionaryHelper::LEVELS), cien
# puntos por banda, cada punto el 1 % de las palabras de la banda.
#
# Por ahora no hay datos: todavía no sabemos cuáles palabras de cada banda dominas o repasas (eso llega
# con la lista de frecuencia real). Así que cada banda sale con `mastered` y `reviewing` en nil y todos
# los puntos `:todo`; la vista entiende nil como "todavía sin datos" y no inventa porcentajes. Para
# conectar los datos reales basta con llenar esos dos conteos en `band`: la vista ya pinta los colores.
class LanguageMap
  DOTS = 100
  # La banda 10 (más de 20.000) no tiene fondo: no se puede partir en cien puntos.
  MAPPED_LEVELS = (1..9).to_a.freeze
  # Dónde empieza cada banda en la lista de frecuencia (los rangos de dictionary.levels).
  STARTS = [ 0, 100, 300, 600, 1_000, 2_000, 3_500, 5_000, 10_000, 20_000 ].freeze

  Band = Struct.new(:level, :words, :mastered, :reviewing, keyword_init: true) do
    def data? = !mastered.nil?

    # :mastered, :reviewing o :todo para cada uno de los cien puntos, en orden (Paco, nota n4: ordenados,
    # no salteados): primero los dominados, luego los que repasas.
    def dots
      done = percent(mastered)
      rev = percent(reviewing)
      Array.new(DOTS) { |i| i < done ? :mastered : (i < done + rev ? :reviewing : :todo) }
    end

    def percent(count)
      return 0 if count.nil? || words.zero?

      [ (100.0 * count / words).floor, DOTS ].min
    end
  end

  attr_reader :user_language

  def initialize(user_language)
    @user_language = user_language
  end

  def bands
    @bands ||= MAPPED_LEVELS.map { |level| band(level) }
  end

  def band(level)
    Band.new(level: level, words: STARTS[level] - STARTS[level - 1], mastered: nil, reviewing: nil)
  end

  # Se abre en la banda que te toca aprender: la de arriba de tu nivel (un nivel N domina 1..N), o la
  # primera si no has puesto nivel.
  def default_level
    level = user_language&.fluency_level.to_i
    level.between?(1, 10) ? [ level + 1, MAPPED_LEVELS.last ].min : MAPPED_LEVELS.first
  end

  # Si ya hay datos de alguna banda (aún no).
  def data? = bands.any?(&:data?)
end
