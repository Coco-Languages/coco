# Pasa las cartas Definición que ya existían de la seña corta al significado completo (Michael, 27/12/2026).
# Solo cambia el frente, y solo si nadie lo editó (sigue siendo la seña que se generó): el progreso, los
# repasos y el dorso no se tocan. Se corre una vez en producción, después de un respaldo; luego se borra.
#
#   FullDefinitionFronts.run                # vista previa: no escribe
#   FullDefinitionFronts.run(apply: true)
class FullDefinitionFronts
  def self.run(apply: false, out: $stdout)
    changed, kept = Flashcard.type_definition.includes(Flashcard::WITH_ANSWER).order(:id).partition { |card| change?(card) }
    Flashcard.transaction do
      changed.each do |card|
        before, after = card.front, CardHints.definition_front(card)
        out.puts "carta #{card.id} · #{card.back}\n  - #{before}\n  + #{after}"
        # con la fila bloqueada y otra vez a prueba: si alguien la editó en este instante, su edición manda
        card.with_lock { card.update!(front: after) if card.front == before } if apply
      end
    end
    kept.each { |card| out.puts "no se toca: carta #{card.id} · #{card.back} · #{card.front}" }
    out.puts "#{changed.size} cambian, #{kept.size} no. #{apply ? 'Escrito.' : 'Nada escrito: con apply: true se guarda.'}"
  end

  def self.change?(card)
    signs = [ card.answer, card.ai_response&.response_json ].map { |data| data.to_h.dig("short_gloss", "disambiguator") }
    signs.include?(card.front) && CardHints.definition_front(card) != card.front
  end
  private_class_method :change?
end
