# Después de crear una acepción con la llamada completa, en segundo plano (no agrega espera a la
# búsqueda): el modelo de fusión (SensePicker.same_sense, Sonnet) la compara con las guardadas del MISMO lema y, si es la misma, la fusiona
# en la más vieja. Así un "¿No es este sentido?" equivocado, o un error del selector, no deja
# duplicados. Diseño: coco-hq/docs/diccionario-por-acepciones.md › "rechazos equivocados".
class SenseDedupeJob < ApplicationJob
  # se encola dentro de transacciones (el lock de SenseRejection): sin esto, el job corre antes del
  # commit, no encuentra la acepción y no fusiona nada
  self.enqueue_after_transaction_commit = true

  def perform(sense_id)
    sense = Sense.find_by(id: sense_id)
    return if sense.nil?

    # mismo lema: "onda" y "qué onda" son lemas distintos aunque compartan palabra
    older = Sense.where(lemma_id: sense.lemma_id).preload(:lemma)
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
