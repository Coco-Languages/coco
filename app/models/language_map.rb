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
    # no salteados): primero los dominados, luego los que repasas. Los límites se redondean acumulados
    # (dominadas, y dominadas + en repaso), así una banda con todas sus palabras contadas no deja un
    # punto vacío falso (revisión de Michael a coco#97: 1 + 199 de 200 daba 0 + 99).
    def dots
      done = percent(mastered)
      seen = percent(mastered.to_i + reviewing.to_i)
      Array.new(DOTS) { |i| i < done ? :mastered : (i < seen ? :reviewing : :todo) }
    end

    def percent(count)
      return 0 if count.nil? || words.zero?

      [ (100.0 * count / words).round, DOTS ].min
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

  # Siempre se abre en el nivel 1, para no atribuirte un nivel (Michael, 21/12): el chip «Nivel N»
  # se leería como "tu nivel". Desde ahí exploras las demás bandas con el selector.
  def default_level = MAPPED_LEVELS.first

  # Si ya hay datos de alguna banda (aún no).
  def data? = bands.any?(&:data?)
end
