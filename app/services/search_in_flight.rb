# La misma búsqueda dos veces mientras la primera sigue esperando a la IA (Paco, 24/11: Enter otra
# vez a los 5 s): la segunda no llama a la IA, espera a la primera y sale reciclada (#recycle la
# encuentra ya guardada). Sin esto eran dos llamadas pagadas y dos respuestas distintas en la misma
# entrada. La llave es usuario + lookup_key (misma palabra, oración, idiomas, modo, modelo, prompt).
#
# En memoria: vale mientras haya un solo proceso (Puma con hilos, ver CLAUDE.md "No Solid
# Cache/Queue/Cable yet"). Con varios procesos haría falta un lock en la base.
class SearchInFlight
  WAIT = 60 # segundos; si la primera no termina antes, la segunda sigue por su cuenta

  @running = Concurrent::Map.new

  class << self
    # Corre el bloque; si ya corre uno con la misma llave, primero espera a que termine (o falle).
    # Devuelve [lo que devuelve el bloque, si esperó].
    def run(key)
      event = Concurrent::Event.new
      running = @running.put_if_absent(key, event)
      if running
        Rails.logger.info("[search] misma búsqueda en curso: se espera a la primera")
        running.wait(WAIT)
        return [ yield, true ]
      end

      begin
        [ yield, false ]
      ensure
        @running.delete(key)
        event.set
      end
    end

    def running?(key) = @running.key?(key)
  end
end
