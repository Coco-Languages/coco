# El tope de dólares de bin/compare (BUDGET), de verdad: antes de cada llamada aparta lo más que puede costar y solo
# la deja salir si cabe junto con lo gastado y lo apartado por las que van en camino. Si no cabe pero hay otras en
# camino, espera: casi siempre cuestan mucho menos y al terminar liberan lugar. Al final puede quedar sin gastar hasta
# lo más que cuesta una llamada (Budget.worst_call).
class Budget
  attr_reader :spent

  def initialize(limit)
    @limit = limit
    @spent = 0.0
    @held = 0.0
    @lock = Mutex.new
    @freed = ConditionVariable.new
  end

  # true = apartado, se puede llamar (y después hay que decir cuánto costó, con settle). false = ya no cabe.
  def reserve(most)
    return true unless @limit

    @lock.synchronize do
      @freed.wait(@lock) while !fits?(most) && @held.positive?
      fits?(most) && (@held += most) && true
    end
  end

  def settle(most, cost)
    @lock.synchronize do
      @held -= most if @limit
      @held = 0.0 if @held < 1e-9 # restos del redondeo
      @spent += cost
      @freed.broadcast
    end
  end

  # Lo más que puede costar un intento: todo el prompt escrito en la caché (1,25x) y la respuesta hasta el máximo.
  # Los tokens de entrada se cuentan de más (uno cada 2 letras; en estos prompts es uno cada ~3).
  def self.worst_attempt(price_in, price_out, input_chars:, max_tokens:)
    (input_chars / 2.0 * 1.25 * price_in + max_tokens * price_out) / 1_000_000.0
  end

  # Lo que se le cuenta a una llamada que falló: si la API la rechazó (400, 429, 529…) no se cobra; si no se sabe
  # (se cortó, no contestó, la respuesta no se entiende), lo peor.
  def self.failed_cost(message, most) = message.match?(/API error \d{3}/) ? 0.0 : most

  private

  def fits?(most) = @spent + @held + most <= @limit + 1e-9
end
