# Después de crear una acepción con la llamada completa, en segundo plano (no agrega espera a la
# búsqueda): Haiku la compara con las guardadas de la MISMA unidad y, si es la misma, la fusiona
# en la más vieja. Así un "¿No es este sentido?" equivocado, o un error del selector, no deja
# duplicados. Diseño: coco-hq/docs/diccionario-por-acepciones.md › "rechazos equivocados".
class SenseDedupeJob < ApplicationJob
  def perform(sense_id)
    sense = Sense.find_by(id: sense_id)
    return if sense.nil?

    # misma unidad exacta: "onda" y "qué onda" son unidades distintas aunque compartan palabra
    older = Sense.where(language_id: sense.language_id, native_language_id: sense.native_language_id, unit_key: sense.unit_key)
                 .where("id < ?", sense.id).order(sense_examples_count: :desc).limit(12).to_a
    return if older.empty?
    return if Rails.env.development? && AiDictionary.api_key.blank?

    choice = SensePicker.same_sense(sense, older)
    sense.merge_into!(older[choice - 1]) if choice.positive?
  rescue StandardError => e
    # sin respuesta no se fusiona nada: un duplicado es mejor que una fusión equivocada
    Rails.logger.warn("SenseDedupeJob(#{sense_id}) falló: #{e.class}: #{e.message}")
  end
end
