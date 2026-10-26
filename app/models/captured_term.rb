class CapturedTerm < ApplicationRecord
  # translation = gloss corto listo para mostrar (ej. en la lista priorizada) sin tener que
  # parsear ai_responses. El flujo viejo (search_controller) lo llena con Google Translate;
  # el AI Dictionary debe escribir aquí su definición de una línea. La respuesta rica completa
  # (definición en ambos idiomas, ejemplos, gramática) vive en ai_responses.response_json.
  #
  # Tres "contextos" distintos, no redundantes:
  #   context          = la oración literal donde apareció el término (alimenta al AI)
  #   contextable      = objeto fuente dentro de Coco (UserOutput/MediaText/Item)
  #   context_url      = fuente externa (ej. la URL de la página desde la extensión Chrome)
  belongs_to :language_role, optional: true
  # contextable_type/id se guardan tal cual: en esta app no existen los modelos de Coco a los que apuntan.
  has_many :ai_responses, dependent: :destroy
  # nullify: si se borra la entrada de la lista, la carta sobrevive (pierde el "Ver más")
  has_many :flashcards, dependent: :nullify

  # captured = se buscó/capturó pero no se ha decidido nada; on_list = en la lista de cosas por aprender;
  # learned = ya se procesó (ej. se convirtió en flashcard); discarded = se decidió no aprenderlo.
  enum :state, { captured: 0, on_list: 1, learned: 2, discarded: 3 }, prefix: :state

  # Banda de número bajo = más frecuente = primero: los huecos más básicos del mapa arriba.
  # priority_score queda solo como desempate para las entradas viejas sin banda.
  scope :prioritized_list, lambda {
    state_on_list.includes(:ai_responses)
                 .order(Arel.sql("frequency_level ASC NULLS LAST, priority_score DESC NULLS LAST, created_at DESC"))
  }

  # Una entrada ya aprendida (tiene carta) no vuelve a la lista: con la deduplicación, volver a
  # buscar algo que ya está en tu mazo devuelve esa misma entrada.
  def add_to_list!
    update!(state: :on_list) unless state_learned?
  end
end
