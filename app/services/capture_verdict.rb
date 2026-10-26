# "¿Vale la pena agregar esto a mi mazo AHORA?"
#
# Regla fija, sin IA. El modelo solo MIDE (frequency_level, transparency); aquí se decide cruzando
# esas medidas con el nivel del usuario. Hacerlo en código y no en el prompt:
#   - la misma palabra da siempre el mismo veredicto;
#   - si el usuario sube de nivel, toda su lista se recalcula gratis, sin volver a llamar a la IA;
#   - el nivel del usuario no entra al prompt, así que el prompt caching sigue pegando;
#   - ajustar la regla es cambiar este archivo, no reescribir el prompt.
#
# Escala compartida (1-10): banda 1 = las 100 palabras más frecuentes … banda 10 = más allá de 20000.
# Un usuario de nivel N "domina" las bandas 1..N.
class CaptureVerdict
  # verdict:
  #   deck_now — agrégala al mazo ya (hueco en tu mapa, o tu siguiente nivel)
  #   later    — guárdala en la lista, todavía no
  #   no_card  — se entiende sola desde tu idioma, no gastes una carta
  #   nil      — no hay con qué decidir (sin banda, o sin nivel del usuario)
  # kind (solo con deck_now), para que la etiqueta diga cuál de los dos casos es:
  #   gap        — banda igual o más básica que tu nivel: un hueco en tu mapa
  #   next_level — justo por encima de tu nivel: tu siguiente nivel
  Result = Struct.new(:verdict, :reason, :kind, keyword_init: true) do
    def as_json(*)
      { verdict: verdict, reason: reason, kind: kind }
    end
  end

  FRONTIER = 1 # cuántas bandas por encima de tu nivel siguen valiendo "ahora"
  REPEAT_BOOST = 1 # capturarla varias veces la acerca una banda

  def self.for(frequency_level:, transparency:, fluency_level:, times_seen: 1)
    return Result.new(verdict: nil, reason: nil) if frequency_level.nil?
    return Result.new(verdict: 'no_card', reason: 'Se entiende sola desde tu idioma') if transparency == 'obvious'
    return Result.new(verdict: nil, reason: 'Fija tu nivel para saber si vale ahora') if fluency_level.nil?

    # Tu propio corpus pesa: si ya te la topaste antes, importa en TU mundo aunque el corpus diga otra cosa.
    effective = times_seen > 1 ? frequency_level - REPEAT_BOOST : frequency_level
    gap = effective - fluency_level

    if gap <= 0
      Result.new(verdict: 'deck_now', kind: 'gap', reason: 'Básica para tu nivel: es un hueco en tu mapa')
    elsif gap <= FRONTIER
      Result.new(verdict: 'deck_now', kind: 'next_level', reason: 'Una banda arriba de tu nivel: tu siguiente nivel')
    else
      Result.new(verdict: 'later', reason: 'Todavía lejos de tu nivel')
    end
  end
end
