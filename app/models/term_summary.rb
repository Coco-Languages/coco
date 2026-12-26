# Lo que la UI necesita de un CapturedTerm sin cargar todas sus ai_responses: el gloss, las
# etiquetas de uso, cuántas veces te lo topaste y el veredicto. Es el `captured_term` de la API.
class TermSummary
  def self.for(term, user_language)
    new(term, user_language).as_json
  end

  # La cabeza de una respuesta en camino (búsqueda en dos tiempos, AiDictionary::HEAD_KEYS) con la
  # forma de as_json, para pintarla igual. Banda y veredicto son provisionales: si el término ya
  # estaba en tu lista, la respuesta completa trae su banda guardada y cuántas veces te lo topaste.
  def self.for_head(head, searched, user_language)
    verdict = CaptureVerdict.for(frequency_level: head["frequency_level"], fluency_level: user_language.fluency_level)
    searched = CaptureSearch.normalized_term(searched)
    term = CaptureSearch.normalized_term(head["lemma"].presence || head["analyzed_unit"].presence || searched)
    # la forma vista entre paréntesis, como en la página del término: "correr (corriste)"
    head.slice("frequency_level", "region", "understood_by", "detected_case", "short_gloss", "form_translation")
        .merge(registers_json(head["register"]))
        .merge("term" => term, "form" => seen(head, searched, term)["form"], "times_seen" => 1, "fluency_level" => user_language.fluency_level,
               "recommendation" => verdict.as_json.stringify_keys)
  end

  # Cómo aparece el término en ESTA búsqueda, junto a su lema. Dos lugares:
  #   form: una sola palabra, entre paréntesis junto al término: "ir (fui · I went)"
  #   here: una frase, en su propia línea con su traducción: "have something done" →
  #         "had his car stolen · le robaron el coche". Es lo que más ayuda a entender la oración
  #         (Michael, 2026-12-25). Sin `text` si lo buscado es un pedazo de la expresión ("wires" de
  #         "get wires crossed"): su traducción es de la expresión, no de ese pedazo.
  # Lo usan la cabeza, la página del término, la definición compartida y la API (extensión).
  def self.seen(response, searched, term)
    response = response.to_h
    unit = CaptureSearch.normalized_term(response["analyzed_unit"])
    searched = CaptureSearch.normalized_term(searched)
    translation = response["form_translation"].presence
    text = if unit.present? && !unit.casecmp?(term.to_s) then unit
    elsif !searched.casecmp?(term.to_s) && (unit.blank? || searched.split.size >= term.to_s.split.size) then searched.presence
    end
    if translation && (text ? text.include?(" ") : unit.present?)
      { "form" => nil, "form_translation" => nil, "here" => { "text" => text, "translation" => translation } }
    else
      # sin traducción, una unidad corregida o ampliada la explica el aviso "Buscaste X"
      text = nil if unit.present? && translation.nil?
      { "form" => text, "form_translation" => (translation if text), "here" => nil }
    end
  end

  # Registros: una lista desde el 2026-10-29 ("no mames": vulgar, slang), un string en respuestas
  # anteriores. `registers` es la lista; `register` el primero (el más importante), para las
  # extensiones que todavía leen uno solo.
  def self.registers_json(value)
    list = Array(value).compact
    { "registers" => list, "register" => list.first }
  end

  def initialize(term, user_language)
    @term = term
    @user_language = user_language
  end

  # sort_by en Ruby y no .order en SQL: en la lista las ai_responses vienen precargadas,
  # así que esto no dispara una query por término
  def initial
    @initial ||= @term.ai_responses.min_by(&:created_at)&.answer || {}
  end

  # Cuántas veces te topaste con el término: una AiResponse inicial (question nil) por captura.
  def times_seen
    [ @term.ai_responses.to_a.count { |r| r.question.nil? }, 1 ].max
  end

  # Ya es carta (learned): "Hueco en tu mapa" / "Para después" ya no dicen nada, el chip se va
  # y la banda queda con su color, como sin veredicto.
  def verdict
    return CaptureVerdict::Result.new(verdict: nil, reason: nil) if @term.state_learned?

    CaptureVerdict.for(frequency_level: @term.frequency_level,
                       fluency_level: @user_language.fluency_level, times_seen: times_seen)
  end

  # `translation` es el gloss ya pegado en una línea (convención heredada, ver CapturedTerm).
  # `short_gloss` expone las dos piezas por separado para que la UI las pinte en líneas distintas.
  def as_json(*)
    # etiquetas de uso: de la respuesta MÁS RECIENTE que las tenga, no de la inicial; así una
    # entrada vieja las gana al volver a buscarla (la banda sí es "la primera gana"; una
    # advertencia de registro no puede faltar)
    tagged = @term.ai_responses.sort_by(&:created_at).reverse
                  .find { |response| response.response_json.is_a?(Hash) && response.response_json.key?("register") }&.answer || {}

    @term.attributes
         .slice("id", "term", "form", "context", "translation", "frequency_level", "state", "note", "created_at")
         .merge("short_gloss" => initial["short_gloss"], "times_seen" => times_seen,
                # sin banda (null) la UI explica por qué: no reconocida, otro idioma o nombre propio
                "detected_case" => initial["detected_case"],
                "other_language_name" => initial["other_language_name"],
                "region" => tagged["region"], "form_translation" => initial["form_translation"],
                "fluency_level" => @user_language.fluency_level, "recommendation" => verdict.as_json.stringify_keys)
         .merge(TermSummary.registers_json(tagged["register"]))
         .merge(options_in_deck)
  end

  # "¿Cómo digo?": qué opciones ya son carta, para que la extensión marque su "+ Carta" como hecho.
  # Solo en esas entradas: la lista no paga una query por término.
  def options_in_deck
    return {} unless initial["detected_case"] == "native_language"

    { "options_in_deck" => TermSummary.option_phrases(@term) }
  end

  # Las opciones de "¿cómo digo?" que ya son carta: extra["option"] (la carta con tu oración tiene
  # la oración de dorso) o, en cartas de antes del 2026-11-09, el dorso mismo.
  def self.option_phrases(term)
    term.flashcards.pluck(:back, :extra).flat_map { |back, extra| [ back, extra.to_h["option"] ] }.compact.uniq
  end
end
