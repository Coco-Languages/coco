# Lo que en la webapp vieja vivía en levels.js, UsageTags.jsx y Gloss.jsx.
# Espejo en coco-extension (render.js y _locales/*/messages.json): si cambian las bandas o las etiquetas, cambian allá también.
module DictionaryHelper
  # Los 10 niveles de frecuencia. Misma escala para las palabras (frequency_level, lo pone la IA)
  # y para el usuario (fluency_level, lo fija él): un usuario de nivel N domina las bandas 1..N.
  # Espejo de las bandas del punto 7 del prompt (AiDictionary::SYSTEM_PROMPT).
  #
  # Los textos viven en config/locales (dictionary.levels.level_N):
  # label = la palabra que se entiende al instante; es de FRECUENCIA, no de importancia.
  # explain = el tooltip del chip: la curva de rendimiento decreciente (McCarthy 2002 / Davies 2005).
  LEVELS = (1..10).to_a.freeze

  # Lo que el backend decide (CaptureVerdict); aquí solo se traduce a texto (dictionary.verdicts).
  # "Al mazo ya" tiene dos casos y la etiqueta dice cuál (dictionary.deck_now_kinds).
  DECK_NOW_KINDS = %w[gap next_level].freeze

  # Etiquetas de uso (punto 10 del prompt): la advertencia que hace falta ANTES de usar el término.
  REGISTERS = %w[colloquial slang vulgar offensive non_standard formal literary technical].freeze
  WARNING_REGISTERS = %w[vulgar offensive].freeze

  # `commonality` viene de la IA con el enum en español (AiDictionary): se traduce al pintar.
  COMMONALITY = { "muy común" => "very_common", "común" => "common", "poco común" => "uncommon",
                  "raro" => "rare" }.freeze

  def level_info(level)
    return nil unless LEVELS.include?(level)

    { level: level, **I18n.t("level_#{level}", scope: "dictionary.levels") }
  end

  def level_tip(info)
    "#{I18n.t("dictionary.level_tip", level: info[:level])}\n#{info[:explain]}"
  end

  # Las opciones del selector "Mi nivel": "4 · domino las 1.000 más usadas".
  def level_options
    LEVELS.map do |level|
      [ I18n.t("dictionary.level_picker.option", level: level, mastery: level_info(level)[:mastery]), level ]
    end
  end

  # Cuántos nativos entienden la acepción (punto 10 c del prompt). "Muchos" o "pocos" se muestra
  # siempre (una palabra común en Chile puede no entenderse fuera); "casi todos", solo si la
  # acepción no es común: en una común es obvio y solo hace ruido.
  UNDERSTOOD_BY = %w[almost_all many few].freeze
  COMMON = [ "muy común", "común" ].freeze

  # region: con una región, la IA lo mide entre los nativos DE ESA REGIÓN (desde el 2026-10-29): la
  # etiqueta dice "en México, lo entiende la mayoría, no todos". "Casi todos" sigue la misma regla que sin región
  # (solo si no es común): una palabra rara que todo mexicano entiende se puede usar allí.
  def understood_by_label(value, commonality, region: nil)
    return nil unless UNDERSTOOD_BY.include?(value)
    # sin commonality (la cabeza que llega primero) no se sabe si es común: "casi todos" espera a la página
    return nil if value == "almost_all" && (commonality.nil? || COMMON.include?(commonality))

    if region.present?
      I18n.t("#{value}_in_region", scope: "dictionary.understood_by", region: region)
    else
      I18n.t(value, scope: "dictionary.understood_by")
    end
  end

  def commonality_label(value)
    key = COMMONALITY[value]
    key ? I18n.t(key, scope: "dictionary.commonality") : value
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
    if rec["verdict"] == "deck_now" && DECK_NOW_KINDS.include?(rec["kind"])
      I18n.t(rec["kind"], scope: "dictionary.deck_now_kinds")
    else
      I18n.t(rec["verdict"], scope: "dictionary.verdicts", default: "")
    end
  end

  # Términos sin banda: no reconocidos, de otro idioma o nombres propios. Sin esto la fila queda muda.
  def no_band_reason(summary)
    return nil if summary["frequency_level"]

    case summary["detected_case"]
    when "unrecognizable" then I18n.t("dictionary.no_band.unrecognizable")
    when "other_language" then [ I18n.t("dictionary.no_band.other_language"), summary["other_language_name"] ].compact.join(" · ")
    when nil then nil # entradas viejas sin respuesta guardada: mejor callar que adivinar
    else I18n.t("dictionary.no_band.proper_noun")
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

  # El idioma META de lo que se escucha (🔊, dictionary/_speak): el de la entrada, o el activo.
  def speak_lang
    # en una definición compartida, el idioma de la palabra (no el de quien la mira)
    (@term&.language || @shared&.language || @trace_response&.language || current_language&.language)&.code
  end

  # La cabeza de una respuesta en camino (searches/_head), con la forma de TermSummary.
  def head_summary(head, searched)
    TermSummary.for_head(head, searched, current_language)
  end
end
