# Lo que en la webapp vieja vivía en levels.js, UsageTags.jsx y Gloss.jsx.
# Espejo en coco-extension/render.js: si cambian las bandas o las etiquetas, cambian allá también.
module DictionaryHelper
  # Los 10 niveles de frecuencia. Misma escala para las palabras (frequency_level, lo pone la IA)
  # y para el usuario (fluency_level, lo fija él): un usuario de nivel N domina las bandas 1..N.
  # Espejo de las bandas del punto 9 del prompt (AiDictionary::SYSTEM_PROMPT).
  #
  # label = la palabra que se entiende al instante; es de FRECUENCIA, no de importancia.
  # explain = el tooltip del chip: la curva de rendimiento decreciente (McCarthy 2002 / Davies 2005).
  LEVELS = [
    { level: 1, label: "Esencial", range: "1–100", mastery: "las 100 más usadas",
      explain: "Está entre las 100 palabras más usadas. Solas cubren cerca de la mitad de cualquier texto." },
    { level: 2, label: "Esencial", range: "100–300", mastery: "las 300 más usadas",
      explain: "Está entre las 300 palabras más usadas: el esqueleto del idioma. Aparece en casi cada oración." },
    { level: 3, label: "Muy común", range: "300–600", mastery: "las 600 más usadas",
      explain: "Está entre las 600 palabras más usadas. Vocabulario de todos los días." },
    { level: 4, label: "Muy común", range: "600–1.000", mastery: "las 1.000 más usadas",
      explain: "Está entre las 1.000 palabras más usadas. Esas 1.000 cubren ~76–88% de lo que lees u oyes. Pocas palabras valen tanto." },
    { level: 5, label: "Común", range: "1.000–2.000", mastery: "las 2.000 más usadas",
      explain: "Está entre la 1.000 y la 2.000. Con las primeras 2.000 cubres ~84–93% de un texto: ya puedes adivinar mucho por contexto." },
    { level: 6, label: "Intermedia", range: "2.000–3.500", mastery: "las 3.500 más usadas",
      explain: "Está entre la 2.000 y la 3.500. Con 3.000 palabras cubres ~88–94%. Cada palabra aquí suma menos, pero sigue sumando." },
    { level: 7, label: "Intermedia", range: "3.500–5.000", mastery: "las 5.000 más usadas",
      explain: "Está entre la 3.500 y la 5.000. Zona de rendimiento decreciente: cada palabra aporta poco por sí sola." },
    { level: 8, label: "Poco común", range: "5.000–10.000", mastery: "las 10.000 más usadas",
      explain: "Está entre la 5.000 y la 10.000. Aporta poco a tu comprensión general: vale si te importa a ti, no por frecuencia." },
    { level: 9, label: "Rara", range: "10.000–20.000", mastery: "las 20.000 más usadas",
      explain: "Está entre la 10.000 y la 20.000. Vocabulario de lector avanzado o de un tema específico." },
    { level: 10, label: "Nicho", range: "más de 20.000", mastery: "más de 20.000",
      explain: "Más allá de la palabra 20.000: nicho, técnica o muy regional. Apréndela solo si te sirve a ti." }
  ].freeze

  # Lo que el backend decide (CaptureVerdict); aquí solo se traduce a texto.
  VERDICT_LABEL = { "deck_now" => "Vale la pena ahora", "later" => "Mejor para después",
                    "no_card" => "No necesita carta" }.freeze
  # "Al mazo ya" tiene dos casos y la etiqueta dice cuál.
  DECK_NOW_KIND_LABEL = { "gap" => "Hueco en tu mapa", "next_level" => "Siguiente nivel (+1)" }.freeze

  # Etiquetas de uso (punto 12 del prompt): la advertencia que hace falta ANTES de usar el término.
  REGISTER_LABEL = { "colloquial" => "Coloquial", "slang" => "Jerga", "vulgar" => "⚠ Vulgar",
                     "offensive" => "⚠ Ofensivo", "formal" => "Formal", "literary" => "Literario",
                     "technical" => "Técnico" }.freeze
  WARNING_REGISTERS = %w[vulgar offensive].freeze

  def level_info(level)
    LEVELS.find { |l| l[:level] == level }
  end

  def level_tip(info)
    "Nivel #{info[:level]} de 10 en frecuencia\n#{info[:explain]}"
  end

  # Semáforo de respaldo por frecuencia absoluta: solo cuando NO hay veredicto (sin nivel fijado).
  def band_tier(level)
    if level <= 4 then "top1000"
    elsif level == 5 then "top2000"
    elsif level <= 7 then "top5000"
    else "rare"
    end
  end

  def verdict_label(rec)
    (rec["verdict"] == "deck_now" && DECK_NOW_KIND_LABEL[rec["kind"]]) || VERDICT_LABEL[rec["verdict"]]
  end

  # Términos sin banda: no reconocidos, de otro idioma o nombres propios. Sin esto la fila queda muda.
  def no_band_reason(summary)
    return nil if summary["frequency_level"]

    case summary["detected_case"]
    when "unrecognizable" then "No reconocida · revisa la ortografía"
    when "other_language" then [ "Otro idioma", summary["other_language_name"] ].compact.join(" · ")
    when nil then nil # entradas viejas sin respuesta guardada: mejor callar que adivinar
    else "Nombre propio"
    end
  end

  # Lo que no se reconoce o está en otro idioma no entra a tu lista ni a tu mazo.
  def capturable?(summary)
    !%w[unrecognizable other_language].include?(summary["detected_case"])
  end

  # Las entradas guardadas antes de que el prompt prohibiera repetir el término vienen como
  # "término => traducción". Se limpia al pintar para no re-generar respuestas ya pagadas.
  def strip_echoed_term(translation, term)
    left, right = translation.to_s.split("=>", 2)
    right && left.strip.casecmp?(term.to_s.strip) ? right.strip : translation.to_s
  end
end
