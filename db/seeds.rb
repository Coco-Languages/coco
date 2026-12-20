# Datos de prueba: un usuario que aprende español desde el inglés, en desarrollo y en la vista previa
# de un PR (Coco.preview?, la siembra bin/docker-entrypoint con preview:seed). En producción no hay
# nada: las cuentas se crean en /registro. Entrar con dev@coco.test / cocococo.
# Se puede correr más de una vez: solo agrega lo que falta.
return if Rails.env.production? && !Coco.preview?

spanish = Language.for_code!("es")
english = Language.for_code!("en")
user = User.find_or_create_by!(email: "dev@coco.test") { |u| u.name = "Dev"; u.password = "cocococo" }
user.user_languages.find_or_create_by!(language: english) { |ul| ul.native = true }
learning = user.user_languages.find_or_create_by!(language: spanish) { |ul| ul.active = true; ul.fluency_level = 4 }

# Palabras y cartas, para que la lista y Repasar tengan algo que mostrar. Con la respuesta
# enlatada (AiDictionary.test_response): si en desarrollo hay ANTHROPIC_API_KEY, no se siembran
# (serían llamadas reales).
if AiDictionary.api_key.present?
  puts "[seeds] hay ANTHROPIC_API_KEY: sin palabras de prueba (serían llamadas reales a la IA)"
elsif learning.captured_terms.none?
  samples = [
    [ "madrugar", "Mañana tengo que madrugar para llegar al tren." ],
    [ "antojo", "Me dio un antojo de churros con chocolate." ],
    [ "ojalá", "Ojalá que no llueva el sábado." ],
    [ "chamba", "Encontré una chamba nueva en el centro." ],
    [ "estrenar", "Hoy voy a estrenar los zapatos que me regalaste." ]
  ]
  terms = samples.map do |word, sentence|
    CaptureSearch.new(user_language: learning, native_language: english,
                      params: { word_or_phrase: word, context_sentence: sentence }).call.term
  end

  # las tres primeras al mazo (dos para hoy, una para dentro de unos días); las otras dos, en la lista
  terms.first(3).each_with_index do |term, i|
    candidate = FlashcardCandidates.for(term).first or next
    card = learning.flashcards.create!(candidate.merge(captured_term: term))
    term.update!(state: :learned)
    next unless i == 2

    card.update!(state: :review, step: nil, stability: 4.0, difficulty: 5.0, interval: 4,
                 last_action_date: 1.day.ago, next_action_date: 3.days.from_now)
  end
end
