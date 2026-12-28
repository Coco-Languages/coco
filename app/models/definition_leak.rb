# ¿La definición completa (primary_meaning) delata la palabra? Es también el frente de la carta
# Definición: quien la lee tiene que producir la palabra, así que no puede traerla (coco#22; «tener mala
# espina» → «… ('me da mala espina')», Michael 2026-12-28). Solo marca (SearchTrace#flags, bin/regression):
# no se regenera nada.
#
# A propósito simple y sin reglas por idioma (sin listas de verbos ligeros, sin raíces, sin prefijos:
# «espina» no es «espinaca»):
#   - una palabra suelta de 3+ letras (el lema, lo buscado, la forma vista), como palabra entera;
#   - una expresión entera, siempre («dig in», «a la vez»);
#   - un trozo de 2+ palabras seguidas de ella, si una tiene 4+ letras («mala espina», «cuenta de»; no «de la»).
# Sin mayúsculas; los acentos cuentan (sí/si, él/el). Una palabra aislada de una expresión («tiempo» en
# «perder el tiempo») NO se marca: la evita el prompt.
class DefinitionLeak
  # words: lo que no debe aparecer (lema, lo buscado, la forma). single_words: false en la versión nativa,
  # donde una palabra suelta puede ser otra que se escribe igual («pan», «red»).
  # Devuelve lo que se coló, o nil.
  def self.find(definition, words, single_words: true)
    text = tokens(definition)
    return nil if text.empty?

    Array(words).compact.map { |word| tokens(word) }.uniq.each do |word|
      if word.size == 1
        return word.first if single_words && word.first.length >= 3 && text.include?(word.first)
      else
        run = runs(word).find { |candidate| contains?(text, candidate) }
        return run.join(" ") if run
      end
    end
    nil
  end

  def self.tokens(text)
    text.to_s.unicode_normalize(:nfc).downcase.scan(/[[:alpha:]]+/)
  end

  # Las secuencias de 2+ palabras seguidas de la expresión, de la más larga a la más corta. La expresión
  # entera cuenta siempre («dig in», «a la vez»); un trozo, solo si una palabra tiene 4+ letras (no «de la»).
  def self.runs(word)
    parts = (2...word.size).to_a.reverse.flat_map { |size| word.each_cons(size).to_a }.select { |run| run.any? { |w| w.length >= 4 } }
    [ word ] + parts
  end

  def self.contains?(text, run)
    text.each_cons(run.size).include?(run)
  end

  private_class_method :tokens, :runs, :contains?
end
