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

# Palabras y cartas, para que la lista y Repasar tengan algo que mostrar. Con respuestas sin IA
# (AiDictionary.preview_answer, o test_response en test): si en desarrollo hay ANTHROPIC_API_KEY,
# no se siembran (serían llamadas reales).
if AiDictionary.api_key.present?
  puts "[seeds] hay ANTHROPIC_API_KEY: sin palabras de prueba (serían llamadas reales a la IA)"
elsif learning.captured_terms.none?
  # las cinco de db/preview_answers.json (respuestas reales de producción): AiDictionary.preview_answer
  samples = [
    [ "salgo", "Salgo de casa a las ocho." ],
    [ "echar la hueva", "Hoy solo quiero echar la hueva." ],
    [ "prístina", "El agua del lago estaba prístina." ],
    [ "wey", "¿Qué onda, wey?" ],
    [ "cubil", "Se encerró en su cubil a leer." ]
  ]
  terms = samples.map do |word, sentence|
    CaptureSearch.new(user_language: learning, native_language: english,
                      params: { word_or_phrase: word, context_sentence: sentence }).call.term
  end

  # las tres primeras al mazo (dos para hoy, una para dentro de unos días); las otras dos, en la lista
  terms.first(3).each_with_index do |term, i|
    candidate = FlashcardCandidates.for(term).first or next
    card = learning.flashcards.create!(candidate.slice(:card_type, :front, :back, :extra)
                                         .merge(captured_term: term, source_response: term.search_response(candidate[:response_id])))
    term.update!(state: :learned)
    next unless i == 2

    card.update!(state: :review, step: nil, stability: 4.0, difficulty: 5.0, interval: 4,
                 last_action_date: 1.day.ago, next_action_date: 3.days.from_now)
  end
  # las otras dos, a la lista hoy: el avance del inicio (Entender) y la racha tienen algo que contar
  terms.last(2).each(&:add_to_list!)
end

# Un texto para Leer, con palabras que ya están en la lista y en el mazo (subrayadas)
unless user.contents.where(language: spanish).exists?
  Content.create!(language: spanish, added_by: user, user_contents: [ UserContent.new(user: user, kind: "input") ], source: "Coco", body: <<~TEXT)
    Un domingo cualquiera

    Los domingos salgo temprano a caminar, cuando el aire todavía está fresco y el lago se ve prístino.
    Después vuelvo a mi cubil, preparo café y me pongo a leer sin prisa.

    Mi amigo dice que eso es echar la hueva, pero a mí me parece el mejor plan de la semana. —Ándale,
    wey, ven conmigo un día —le digo. Él siempre contesta que ya veremos.
  TEXT
end
