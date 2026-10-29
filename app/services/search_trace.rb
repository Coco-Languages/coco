# Qué pasó en una búsqueda, leído de su ai_responses.meta (lo escribe CaptureSearch): el camino, y
# el modelo, los segundos y los tokens de cada llamada. Lo usa /admin/busquedas.
class SearchTrace
  # [paso, prefijo en meta]: la llamada completa no lleva prefijo ("model", "seconds", "usage")
  STEPS = [ [ :picker, "picker_" ], [ :translator, "translator_" ], [ :full, "" ], [ :late_picker, "late_picker_" ] ].freeze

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
end
