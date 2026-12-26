# Después de crear una acepción con la llamada completa, en segundo plano (no agrega espera a la
# búsqueda): el modelo de fusión (SensePicker.find_duplicate, Sonnet) la compara con las guardadas del MISMO lema y, si es la misma, la fusiona
# en la más vieja. Así un "¿No es este sentido?" equivocado, o un error del selector, no deja
# duplicados. Diseño: coco-hq/docs/diccionario-por-acepciones.md › "rechazos equivocados".
class SenseDedupeJob < ApplicationJob
  # se encola dentro de transacciones (el lock de SenseRejection): sin esto, el job corre antes del
  # commit, no encuentra la acepción y no fusiona nada
  self.enqueue_after_transaction_commit = true

  # rejected_id/sentence: la nueva salió de un "¿No es este sentido?" sobre esa acepción en esa
  # oración; el modelo lo sabe y solo fusiona en ella si el usuario claramente se equivocó.
  def perform(sense_id, rejected_id = nil, sentence = nil)
    sense = Sense.find_by(id: sense_id)
    return if sense.nil? || sense.merged_into_id

    # mismo lema: "onda" y "qué onda" son lemas distintos aunque compartan palabra
    older = Sense.live.where(lemma_id: sense.lemma_id).preload(:lemma)
                 .where("id < ?", sense.id).order(sense_examples_count: :desc).limit(12).to_a
    return if older.empty?
    return if Rails.env.development? && AiDictionary.api_key.blank?

    rejected = older.find { |s| s.id == rejected_id.to_i } if rejected_id
    choice = SensePicker.find_duplicate(sense, older, rejected: rejected && { sense: rejected, sentence: sentence })
    return unless choice.positive?

    sense.merge_into!(older[choice - 1], { "model" => SensePicker.dedupe_model, "choice" => choice,
                                           "candidates" => older.map(&:id), "rejected_id" => rejected&.id,
                                           "sentence" => (sentence if rejected) }.compact)
    translate_missing(sense, older[choice - 1])
  rescue StandardError => e
    # sin respuesta no se fusiona nada: un duplicado es mejor que una fusión equivocada
    Rails.logger.warn("SenseDedupeJob(#{sense_id}) falló: #{e.class}: #{e.message}")
    Rails.error.report(e, handled: true)
  end

  private

  # Los nativos que tenía la duplicada y no la que quedó: se traducen los ejemplos de la que quedó. Si uno
  # falla, la fusión se queda y lo traduce la próxima búsqueda de alguien con ese nativo.
  def translate_missing(duplicate, target)
    duplicate.translations.preload(:native_language).each do |translation|
      SenseTranslator.ensure!(target, translation.native_language)
    rescue StandardError => e
      Rails.logger.warn("SenseDedupeJob: la acepción #{target.id} quedó sin traducir a #{translation.native_language&.code}: #{e.class}: #{e.message}")
      Rails.error.report(e, handled: true)
    end
  end
end
