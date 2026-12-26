# Las reglas para leer la respuesta estructurada del AI Dictionary (el hash con la forma de
# AiDictionary::OUTPUT_SCHEMA, venga de la IA, de ai_responses o de una acepción): qué clase de
# respuesta es, si sirve y cuál es cada opción. Solo reglas: no cambia lo que se guarda, y las vistas
# leen el hash directo.
class DictionaryAnswer
  def initialize(data)
    @data = data.is_a?(Hash) ? data : {}
  end

  # "¿Qué quiere decir?" (la palabra está en el idioma meta) y "¿cómo digo?" (en tu idioma): lo que la IA
  # detectó, no la pestaña.
  def target?
    @data["detected_case"] == "target_language"
  end

  def native?
    @data["detected_case"] == "native_language"
  end

  # Una oración entera o un trozo libre: no es entrada de diccionario, y la IA deja lemma en null. Las
  # respuestas de antes de que existiera el campo no traen la clave: esas no cuentan.
  def sentence?
    target? && @data.key?("lemma") && @data["lemma"].nil?
  end

  # Lo que le falta para servirle a alguien, según la clase; [] = sirve. Una oración vale solo con su
  # traducción (8 de las 11 de producción sin definición estaban bien, 26/12/2026) y los ejemplos nunca son
  # obligatorios. Otro idioma o irreconocible ya es una respuesta: la app dice eso. Sin una clase conocida
  # (nil, {}, un detected_case inventado) no es una respuesta.
  def missing
    case @data["detected_case"]
    when "target_language" then missing_meaning
    when "native_language" then options.any? { |option| option["target_phrase"].present? } ? [] : %w[translation_options]
    when "other_language", "unrecognizable" then []
    else %w[detected_case]
    end
  end

  def usable?
    missing.empty?
  end

  # La opción de una carta: la de alguna de estas frases (la elegida, extra["option"], o su dorso).
  def option(*phrases)
    options.find { |option| option["target_phrase"].present? && phrases.include?(option["target_phrase"]) }
  end

  # Las opciones de "¿cómo digo?"
  def options
    Array(@data["translation_options"]).grep(Hash)
  end

  private

  def missing_meaning
    needed = { "translation" => text("short_gloss", "translation") }
    unless sentence?
      needed.merge!("disambiguator" => text("short_gloss", "disambiguator"),
                    "meaning" => text("meaning", "target_language_version", "primary_meaning"),
                    "native_meaning" => text("meaning", "native_language_version", "primary_meaning"))
    end
    needed.select { |_, value| value.blank? }.keys
  end

  # Como dig, pero algo con otra forma (un texto donde iba un hash) es que falta, no un error.
  def text(*path)
    path.reduce(@data) { |part, key| part[key] if part.is_a?(Hash) }
  end
end
