# Qué pasó en una búsqueda, leído de su ai_responses.meta (lo escribe DictionaryLookup): el camino, y
# el modelo, los segundos y los tokens de cada llamada. Lo usa /admin/busquedas.
class SearchTrace
  # [paso, prefijo en meta]: la llamada completa no lleva prefijo ("model", "seconds", "usage");
  # unusable = la primera, si llegó vacía y se repitió (AiDictionary.lookup)
  STEPS = [ [ :picker, "picker_" ], [ :translator, "translator_" ], [ :unusable, "unusable_" ], [ :full, "" ], [ :late_picker, "late_picker_" ] ].freeze

  attr_reader :response, :sense

  def initialize(response, sense: nil)
    @response = response
    @sense = sense
  end

  def meta
    @meta ||= response.meta.to_h
  end

  def answer
    response.response_json.to_h
  end

  def path
    return :recycled if meta["recycled_from"]
    return meta["translator_model"] ? :reused_translated : :reused if meta["reused_sense"]
    return :late_pick if meta["late_picker_choice"].to_i.positive?
    return :new_sense if new_sense?

    meta["sense_id"] ? :existing_sense : :no_sense
  end

  # La acepción nace en la misma búsqueda, justo antes de guardar la respuesta. Si después se
  # fusionó, sense_id ya apunta a la vieja y esto dice "existente".
  def new_sense?
    sense.present? && sense.created_at.between?(response.created_at - 10.seconds, response.created_at)
  end

  # [{ step:, model:, seconds:, usage: }] de las llamadas que hubo. Una reciclada no llamó a nadie
  # (su "model" es el de la respuesta original).
  def calls
    STEPS.filter_map do |step, prefix|
      next if step == :full && meta["recycled_from"]

      model = meta["#{prefix}model"]
      next if model.blank?

      { step: step, model: model.delete_prefix("claude-"), seconds: meta["#{prefix}seconds"], usage: meta["#{prefix}usage"].to_h }
    end
  end

  def seconds
    calls.sum { |call| call[:seconds].to_f }.round(1)
  end

  SLOW_HEAD_SECONDS = 5

  # Señales de que algo salió mal sin dar error (reglas, sin IA). Cada bug que se encuentre en una
  # búsqueda real y se pueda detectar con una regla entra aquí. duplicate: la entrada comparte
  # acepción (o "sin acepción" y texto) con otra entrada viva del mismo usuario (la calcula
  # Admin::SearchesController para toda la página).
  #   unusable_answer la respuesta guardada no tiene ni traducción (DictionaryAnswer#missing): quien buscó vio una
  #                   página vacía. Desde el 26/12/2026 no se guarda ninguna así
  #   picker_error    el selector falló o se cortó (cae a la llamada completa: más lenta y cara)
  #   no_sense        una palabra suelta, con oración y en el idioma meta, quedó sin acepción (¿sin lema?)
  #   uses_word       la definición completa (el frente de la carta) delata la palabra: la usa, o 2+ palabras seguidas
  #                   de la expresión («me da mala espina»), en cualquiera de las dos versiones (DefinitionLeak, coco#22)
  #   slow_head       el gloss tardó más de SLOW_HEAD_SECONDS
  #   repaired_text   el modelo escapó dos veces ("opci\u00f3n") o rompió los acentos ("mÃĄquina"), y AiText lo
  #                   arregló al leer; "…" = había un corte
  #   garbled_text    la respuesta guardada TODAVÍA tiene escapes o acentos rotos: el usuario los ve (vieja, sin ai_text:repair, o un
  #                   escape que AiText no cubre)
  #   foreign_letters la respuesta guardada tiene letras de ningún idioma ofrecido ("mĆ”s", "comķn"): casi seguro una
  #                   forma nueva de acentos rotos que AiText no conoce. Se agrega a AiText y se corre ai_text:repair
  #   untranslated_form  la forma vista vino copiada de la oración en vez de traducida; se ocultó
  #   loose_options   "¿cómo digo?" mostró opciones loose con ⚠️ (AiDictionary.rank_options; dropped_options en las de
  #                   antes del 2026-11-28, que las ocultaban): ver si de verdad no encajaban
  #   duplicate_entry dos entradas para lo mismo (las entradas estrictas, coco#19, no deberían dejarlo)
  def flags(duplicate: false)
    list = []
    list << :unusable_answer unless DictionaryAnswer.new(answer).usable?
    list << :picker_error if meta["picker_error"].present?
    list << :no_sense if no_sense?
    list << :uses_word if uses_word?
    list << :slow_head if meta["head_seconds"].to_f > SLOW_HEAD_SECONDS
    if AiText.garbled?(answer) then list << :garbled_text
    elsif AiText.foreign_letters(answer).any? then list << :foreign_letters
    elsif meta["repaired_text"] then list << :repaired_text
    end
    list << :untranslated_form if meta["untranslated_form"].present?
    list << :loose_options if meta["loose_options"].present? || meta["dropped_options"].present?
    list << :duplicate_entry if duplicate
    list
  end

  private

  def target_language?
    answer["detected_case"] == "target_language"
  end

  def no_sense?
    searched = meta["searched_term"].to_s.strip
    target_language? && meta["context_sentence"].present? && searched.present? && !searched.match?(/\s/) &&
      (response.captured_term ? response.captured_term.sense_id : meta["sense_id"]).nil?
  end

  # Palabras de menos de 3 letras se saltan: "a", "de" salen en cualquier definición.
  # DefinitionLeak, en las dos versiones: la nativa solo por 2+ palabras seguidas (una suelta puede ser
  # otra palabra que se escribe igual en el otro idioma)
  def uses_word?
    return false unless target_language?

    meaning = answer["meaning"].to_h
    words = [ answer["lemma"], meta["searched_term"], response.captured_term&.form ]
    DefinitionLeak.find(meaning.dig("target_language_version", "primary_meaning"), words).present? ||
      DefinitionLeak.find(meaning.dig("native_language_version", "primary_meaning"), words, single_words: false).present?
  end
end
