require "rails_helper"

# El recorrido de la app web: entrar → buscar → lista → carta → estudiar.
RSpec.describe "App web", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user, fluency_level: 4) }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  it "guarda la zona horaria del navegador (cookie tz) y la ignora si no es válida" do
    cookies["tz"] = "America/New_York"
    get "/estudiar"
    expect(user.reload.time_zone).to eq("America/New_York")

    cookies["tz"] = "Marte/Olympus"
    expect(Rails.logger).to receive(:warn).with(/\[tz\] user #{user.id}: cookie tz "Marte\/Olympus"/)
    get "/estudiar"
    expect(user.reload.time_zone).to eq("America/New_York")
  end

  it "avisa en el log si una cuenta sin zona llega sin cookie tz" do
    allow(Rails.logger).to receive(:warn)
    get "/estudiar"
    expect(Rails.logger).to have_received(:warn).with(/\[tz\] user #{user.id}: cookie tz nil/)
  end

  it "«¿cómo digo?»: tu oración como la escribiste, y debajo las erratas que se corrigieron para la carta" do
    term = role.captured_terms.create!(term: "jog your memory", state: :on_list)
    search = term.ai_responses.create!(question: nil, meta: { "context_sentence" => "Put it their to jog your memory" }, response_json: {
      "detected_case" => "native_language", "corrected_sentence" => "Put it there to jog your memory",
      "translation_options" => [ { "target_phrase" => "refrescar la memoria", "native_translation" => "refresh your memory" } ]
    })

    get "/terminos/#{term.id}", params: { respuesta: search.id }
    expect(response.body).to include("“Put it their to jog your memory”")
    expect(response.body).to match(%r{class="aidict-sentence-fix">[^<]*their → there</span>})

    search.update!(response_json: search.response_json.merge("corrected_sentence" => ""))
    get "/terminos/#{term.id}", params: { respuesta: search.id }
    expect(response.body).not_to include("aidict-sentence-fix")
  end

  it "la carta muestra en el frente la región de lo que hay que producir (la de ESA opción en ¿cómo digo?)" do
    term = role.captured_terms.create!(term: "peanut butter", state: :learned)
    search = term.ai_responses.create!(question: nil, meta: {}, response_json: {
      "detected_case" => "native_language",
      "translation_options" => [
        { "target_phrase" => "crema de cacahuate", "native_translation" => "peanut butter", "region" => "México" },
        { "target_phrase" => "mantequilla de maní", "native_translation" => "peanut butter", "region" => "" }
      ]
    })
    mexico = role.flashcards.create!(captured_term: term, ai_response: search, card_type: "term_translation", front: "peanut butter",
                                     back: "crema de cacahuate", extra: { "option" => "crema de cacahuate" })
    get "/estudiar"
    expect(response.body).to include("study-region", "📍 México")
    # la región va arriba de la carta, antes del frente
    expect(response.body.index("study-region")).to be < response.body.index("cc-flash-prompt")

    mexico.destroy!
    role.flashcards.create!(captured_term: term, ai_response: search, card_type: "term_translation", front: "peanut butter", back: "mantequilla de maní")
    get "/estudiar"
    expect(response.body).not_to include("study-region") # sin región: se usa en todo el idioma
  end

  it "el día de estudio corre en la zona del usuario y empieza a las 4 am" do
    user.update!(time_zone: "America/New_York")
    card = role.flashcards.create!(card_type: "definition", front: "de madrugada", back: "b")
    # viernes 30, 8 pm en Nueva York (sábado 31, 00:00 UTC): la de las 3 am del sábado aún es de hoy
    travel_to Time.utc(2026, 10, 31, 0, 0) do
      card.update!(next_action_date: Time.utc(2026, 10, 31, 7, 0)) # 3 am Nueva York
      get "/estudiar"
      expect(response.body).to include("de madrugada")

      card.update!(next_action_date: Time.utc(2026, 10, 31, 9, 0)) # 5 am Nueva York: es de mañana
      get "/estudiar"
      expect(response.body).not_to include("de madrugada")
    end
  end

  it "sin sesión manda a entrar" do
    delete "/salir"
    get "/"
    expect(response).to redirect_to("/entrar")
  end

  it "rechaza una contraseña incorrecta" do
    delete "/salir"
    post "/entrar", params: { email: "michael@example.com", password: "nop" }
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "busca, agrega a la lista, saca una carta y la estudia" do
    get "/?word=llevar&go=1"
    expect(response.body).to include('value="llevar"')

    post "/buscar", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
    term = CapturedTerm.last
    expect(response).to redirect_to(term_path(term, buscado: "llevar", de_una: 1, respuesta: term.ai_responses.sole.id))
    follow_redirect!
    expect(response.body).to include("test gloss for llevar", "significado de prueba", "Gap in your map")
    expect(response.body).to include("Your sentence:") # la oración que escribiste, fuera de la tarjeta
    expect(response.body).to include("“Llevo dos horas esperando.”")
    # 🔊 la palabra y tu oración, con la voz del navegador en el idioma meta
    expect(response.body).to include('data-speak-text-value="llevar"', 'data-speak-text-value="Llevo dos horas esperando."',
                                     %(data-speak-lang-value="#{role.language.code}"))
    expect(response.body).not_to include("Remove from the list") # búsqueda nueva: sin descartar
    # el selector: el meta con su nombre y "Bilingual"; sin pestaña de solo tu idioma (2026-12-17)
    expect(response.body).to include(">Bilingual</button>", 'data-lang-view="target"')
    expect(response.body.scan(/data-langview-target="button" data-view="(\w+)"/).flatten).to eq(%w[target both])
    expect(response.body).not_to include(">English</button>")

    # otra búsqueda de la misma entrada con otra oración: sale la de esta búsqueda
    post "/buscar", params: { word: "llevar", context: "Me llevé el libro.", mode: "meaning" }
    follow_redirect!
    expect(response.body).to include("“Me llevé el libro.”")
    expect(response.body).not_to include("“Llevo dos horas esperando.”")
    get "/terminos/#{term.id}" # desde la lista: la de la entrada
    expect(response.body).to include("“Llevo dos horas esperando.”")

    patch "/terminos/#{term.id}/lista"
    expect(term.reload).to be_state_on_list
    get "/lista"
    expect(response.body).to include("llevar", "Most important now")
    get "/terminos/#{term.id}"
    expect(response.body).to include("Remove from the list") # en la lista sí se puede quitar

    get "/terminos/#{term.id}/carta"
    expect(response.body).to include("Definition", "Translation", "Phrase")
    # la carta sale de la búsqueda que se veía (sin ?respuesta=, la primera): su id viaja en el formulario
    first = term.ai_responses.min_by(&:created_at)
    expect(Nokogiri::HTML(response.body).css("form.aidict-cardopt input[name=response_id]").map { |i| i["value"] }.uniq).to eq([ first.id.to_s ])

    post "/terminos/#{term.id}/carta",
         params: { card_type: "definition", front: "(sentido de prueba)", back: "llevar", extra: { hint: "carry" }, response_id: first.id }
    expect(term.reload).to be_state_learned
    card = Flashcard.last
    expect(card.extra).to eq("hint" => "carry")
    expect(card.context).to eq("Llevo dos horas esperando.")

    # Opción A (Michael, 23/12/2026): desde la otra búsqueda, la carta guarda SU oración
    second = term.ai_responses.create!(response_json: first.response_json, meta: first.meta.merge("context_sentence" => "Me lo llevé."),
                                       created_at: 1.minute.from_now)
    get "/terminos/#{term.id}/carta?respuesta=#{second.id}"
    expect(Nokogiri::HTML(response.body).at_css("form.aidict-cardopt input[name=response_id]")["value"]).to eq(second.id.to_s)
    post "/terminos/#{term.id}/carta", params: { card_type: "term_translation", front: "carry", back: "llevar", response_id: second.id }
    expect(Flashcard.last.context).to eq("Me lo llevé.")
    Flashcard.last.destroy
    term.update!(state: :learned)

    get "/estudiar"
    expect(response.body).to include("(sentido de prueba)", "Llevo dos horas esperando.", "Forgot", "Barely got it", "Got it")
    # el Rating de Paco (21/12): cuatro en fila, cada uno con su tono (colores de Anki, Michael 21/12)
    rating = Nokogiri::HTML(response.body).css(".cc-rate .cc-rate-btn")
    expect(rating.map { |b| b["class"][/is-\w+/] }).to eq(%w[is-again is-hard is-good is-easy])
    expect(rating.map { |b| b["data-quality"] }).to eq(%w[wrong hard good easy])
    # la carta de Paco: dos caras, el dorso apagado (inert) y las notas debajo, escondidas hasta voltearla
    page = Nokogiri::HTML(response.body)
    expect(page.at_css(".cc-flash-face.is-back[inert] .cc-flash-correct")).to be_present
    expect(page.at_css(".is-back .study-asked").text).to eq(page.at_css(".cc-flash-prompt").text) # lo que pedía, también al dorso
    expect(page.at_css(".cc-flash > .cc-rate[hidden]")).to be_present
    expect(page.at_css(".study-answer")["placeholder"]).to eq("Your answer (optional)")
    # apagado por una pista, el motivo sale en lugar del intervalo (Rating de Paco)
    expect(rating.map { |b| b.at_css(".cc-rate-reason").text }).to all(eq("Not with a hint"))
    expect(response.body).to include(%(data-speak-text-value="Llevo dos horas esperando.")) # 🔊 en la oración de captura de la carta

    patch "/estudiar/#{card.id}", params: { quality: "good" }
    expect(card.reload.step).to eq(1)
    expect(response).to redirect_to("/estudiar")

    get "/cartas/#{card.id}/fuente"
    expect(response.body).to include("significado de prueba")
  end

  it "el contador: total de hoy, medio paso en la barra, +1 al terminar una y puntitos en las que aprenden" do
    nueva = role.flashcards.create!(card_type: "definition", front: "nueva", back: "a")
    repaso = role.flashcards.create!(card_type: "definition", front: "de repaso", back: "b", state: :review,
                                     stability: 5, difficulty: 5, last_action_date: 5.days.ago,
                                     next_action_date: 1.minute.from_now)

    get "/estudiar"
    expect(response.body).to include("2 cards today", "nueva", 'aria-label="0 of 2 right answers"')
    assert_select "[data-row=unseen] .aidict-progress-n", "2"
    assert_select ".aidict-progress-plus", 0

    patch "/estudiar/#{nueva.id}", params: { quality: "good" } # paso 1: le falta un acierto, vuelve en 10 min
    follow_redirect!
    expect(response.body).to include("2 cards today", "de repaso") # nada terminado todavía: sin "0 de 2"
    assert_select "[data-row=one_left] .aidict-progress-n", "1"
    assert_select ".aidict-progress-fill[style*='width: 25.0%']" # media carta de 2
    assert_select ".aidict-progress-fill[style*='--from: 0.0%']" # crece desde donde estaba
    assert_select ".aidict-pips", 0 # la de repaso no lleva puntitos
    assert_select ".aidict-progress-plus", 0

    patch "/estudiar/#{repaso.id}", params: { quality: "good" } # sale de hoy
    follow_redirect!
    expect(response.body).to include("1 of 2 done", "+1", 'aria-label="1 of 2 right answers"')
    assert_select ".aidict-progress-fill[style*='width: 75.0%']"

    patch "/estudiar/#{nueva.id}", params: { quality: "easy" } # la última: fin del día, con la racha (Paco)
    follow_redirect!
    page = Nokogiri::HTML(response.body)
    expect(page.at_css(".study-fin--celebrate .study-fin-title").text.squish).to eq("That's 1 day in a row!")
    expect(page.at_css(".study-fin--celebrate .study-fin-text").text).to eq("You reviewed 2 cards. Today counts toward your streak.")
    expect(page.css(".study-fin-week .cc-streak-day.is-today.is-done").size).to eq(1)
    expect(page.at_css(".study-fin-actions a[href='/consumir']").text).to eq("Continue with Consume") # a Consumir le falta
    expect(page.text).not_to include("all three") # la regla de Michael: la racha no pide las tres metas
    assert_select ".tabbar", 0 # sesión enfocada

    get "/estudiar" # volver a abrirla ya terminada: sin fiesta, con lo que queda del día
    page = Nokogiri::HTML(response.body)
    assert_select ".study-fin--celebrate", 0
    expect(page.at_css(".study-fin-title").text).to eq("You finished your cards")
    expect(page.at_css(".study-fin-overline").text).to eq("To wrap up the day")
    expect(page.at_css(".study-fin-row .study-fin-count").text).to eq("2/7") # las dos cartas de hoy (sin palabra) cuentan
    expect(page.at_css(".study-fin-row .cc-lrow-sub").text).to eq("5 new words to go")
    expect(page.at_css(".study-fin-actions a[href='/']").text).to eq("Back to home")
  end

  it "Repasar es una sesión enfocada: sin pestañas, y la X la termina" do
    role.flashcards.create!(card_type: "definition", front: "nueva", back: "a")
    get "/estudiar"
    assert_select ".tabbar", 0
    assert_select ".study-top a.study-close[href='/'][aria-label='End session']"
    get "/lista"
    assert_select ".tabbar", 1
  end

  it "con la meta de Consumir cumplida, el final lleva solo al inicio" do
    user.update!(daily_new_words_goal: 1)
    term = role.captured_terms.create!(term: "llevar")
    term.add_to_list!
    card = role.flashcards.create!(card_type: "definition", front: "nueva", back: "a")
    card.update!(last_action_date: Time.current, next_action_date: Fsrs.day_start + 2.days)
    get "/estudiar"
    page = Nokogiri::HTML(response.body)
    expect(page.css(".study-fin-actions a").map { |a| a["href"] }).to eq(["/"])
    expect(page.at_css(".study-fin-row .cc-lrow-sub")).to be_nil
  end

  it "una carta fallada no sale dos veces seguidas si queda otra (aunque las demás esperen sus 10 min)" do
    fallada = role.flashcards.create!(card_type: "definition", front: "la fallada", back: "a")
    otra = role.flashcards.create!(card_type: "definition", front: "la que espera", back: "b",
                                   step: 1, last_action_date: 1.minute.ago, next_action_date: 9.minutes.from_now)

    patch "/estudiar/#{fallada.id}", params: { quality: "wrong" } # +1 min: antes que la de +10 min
    follow_redirect!
    expect(response.body).to include("la que espera")

    patch "/estudiar/#{otra.id}", params: { quality: "wrong" }
    follow_redirect!
    expect(response.body).to include("la fallada") # se turnan

    otra.destroy
    patch "/estudiar/#{fallada.id}", params: { quality: "wrong" }
    follow_redirect!
    expect(response.body).to include("la fallada") # sola en la cola: vuelve ella
  end

  it "¿cómo digo?: cada opción es su fila, con su banda y su enlace a la búsqueda normal; sin «al mazo»" do
    term = role.captured_terms.create!(term: "give away")
    term.ai_responses.create!(question: nil, meta: {}, response_json: {
      "detected_case" => "native_language", "frequency_level" => 3,
      "short_gloss" => { "disambiguator" => "to reveal a secret", "translation" => "revelar, soplar" },
      "translation_options" => [
        { "target_phrase" => "revelar", "native_translation" => "to reveal", "usage_note_target_lang" => "neutral",
          "usage_note_native_lang" => "neutral", "frequency_level" => 3, "registers" => [ "neutral" ], "region" => "",
          "sentence_in_target" => "Reveló la respuesta antes de que pudiera adivinar." },
        { "target_phrase" => "soplar", "native_translation" => "to tip off", "usage_note_target_lang" => "coloquial",
          "usage_note_native_lang" => "colloquial", "frequency_level" => 5, "registers" => [ "vulgar" ], "region" => "España", "fit" => "loose",
          "sentence_in_target" => "" }
      ]
    })

    get "/terminos/#{term.id}"

    body = response.body
    expect(body).to include("See entry", "📍 España", "aidict-chip--region", "aidict-chip--warning")
    expect(body.scan("⚠️ May be misread").size).to eq(1) # solo la loose
    expect(body.scan("aidict-chip--level").size).to eq(2) # una por opción, ninguna en la cabeza
    expect(body).not_to include("to reveal a secret", "revelar, soplar") # sin seña ni traducción en la cabeza
    # 🔊 cada opción y su oración en el idioma meta; la cabeza no (es tu palabra)
    expect(body).to include('data-speak-text-value="revelar"', 'data-speak-text-value="Reveló la respuesta antes de que pudiera adivinar."')
    expect(body).not_to include('data-speak-text-value="give away"')
    expect(body).to include("word=revelar", "context=Revel%C3%B3+la+respuesta", "go=1")
    expect(body).to include("/?go=1&amp;mode=meaning&amp;word=soplar") # sin oración, sin context
    expect(body).not_to include("Add to my list", "+ Add a note")
    expect(body.scan("Add to deck").size).to eq(2) # el de cada fila, ninguno arriba
    # cada "Añadir al mazo" dice de qué respuesta sale la carta (Michael, 24/11: sin ambigüedad)
    expect(body).to include("opcion=1&amp;respuesta=#{term.ai_responses.first.id}")
    expect(body).not_to include("Discard", "Remove from the list") # búsqueda nueva: sin descartar

    # "+ Card" en la segunda fila (sin oración): abre su única carta para elegirla, sin IA
    get "/terminos/#{term.id}/carta?opcion=1"
    expect(response.body).to include("give away", "soplar") # frente = lo que buscaste
    expect(response.body).not_to include("to reveal", "to tip off") # la traducción de vuelta queda de pista
    post "/terminos/#{term.id}/carta", params: { card_type: "term_translation", front: "to tip off", back: "soplar",
                                                extra: { hint: "colloquial", option: "soplar" } }
    expect(response).to redirect_to("/terminos/#{term.id}") # de vuelta a la misma página
    card = Flashcard.last
    expect([ card.card_type, card.front, card.back, card.extra ]).to eq([ "term_translation", "to tip off", "soplar", { "hint" => "colloquial", "option" => "soplar" } ])
    expect(flash[:notice]).to eq("Card added to your deck: “to tip off” → “soplar”") # se ve qué carta se creó
    expect(term.reload).to be_state_learned
    get "/terminos/#{term.id}"
    expect(response.body).to include("✓ In deck", "Add to deck") # soplar hecha, revelar todavía no
    expect(response.body).not_to include("Already in your deck")

    # con tu oración: dos cartas para elegir, con tu oración (frente = tu oración, dorso = en meta con
    # esa opción) o solo la frase
    term.ai_responses.first.update!(meta: { "context_sentence" => "He gave away the answer before I could guess." })
    candidates = FlashcardCandidates.for(term.reload).select { |c| c[:option] == 0 }
    expect(candidates.map { |c| [ c[:card_type], c[:front], c[:back] ] }).to eq([
      [ "phrase_translation", "He gave away the answer before I could guess.", "Reveló la respuesta antes de que pudiera adivinar." ],
      [ "term_translation", "give away", "revelar" ]
    ])
    get "/terminos/#{term.id}/carta?opcion=0"
    expect(response.body).to include("He gave away the answer before I could guess.", "give away")
    expect(response.body).to include("With your sentence", "Just the phrase")
    post "/terminos/#{term.id}/carta", params: candidates.first.slice(:card_type, :front, :back, :extra)
    get "/terminos/#{term.id}"
    expect(response.body.scan("✓ In deck").size).to eq(2)
    # idioma de lectura: también aquí el meta por defecto (sin pestaña de solo tu idioma, 2026-12-17)
    expect(response.body).to include('data-lang-view="target"', 'data-langview-key-value="langViewOptions"')
    expect(response.body).not_to include('aidict-option-sentence lv-target')

    term.update!(state: :on_list) # las viejas que ya estaban en la lista guardan sus botones
    get "/terminos/#{term.id}"
    expect(response.body).to include("Add to deck")
  end

  it "la nota de la entrada: se escribe al sacar la carta, sale solo en el dorso y se edita" do
    post "/buscar", params: { word: "llevar", context: "Llevo dos horas esperando.", mode: "meaning" }
    term = CapturedTerm.last
    get "/terminos/#{term.id}"
    expect(response.body).to include("+ Add a note")

    patch "/terminos/#{term.id}/nota", params: { note: "Paco: así se dice en México" }
    expect(term.reload.note).to eq("Paco: así se dice en México")
    get "/lista"
    get "/terminos/#{term.id}"
    expect(response.body).to include("Paco: así se dice en México")

    get "/terminos/#{term.id}/carta"
    expect(response.body).to include("Note (optional)", "Paco: así se dice en México")
    post "/terminos/#{term.id}/carta", params: { card_type: "definition", front: "frente", back: "llevar", note: "otra nota" }
    expect(term.reload.note).to eq("otra nota")

    get "/estudiar"
    expect(response.body).to include("otra nota") # en el dorso (oculto hasta revelar), debajo de la respuesta
    expect(response.body.index("otra nota")).to be > response.body.index("cc-flash-correct")

    card = Flashcard.last
    patch "/cartas/#{card.id}", params: { front: "frente", back: "llevar", note: "" }
    expect(term.reload.note).to be_nil
  end

  it "las pistas: una por toque, quitan botones y el servidor topa la nota" do
    term = role.captured_terms.create!(term: "llevar", state: :learned)
    search = term.ai_responses.create!(question: nil, meta: {}, response_json: {
      "detected_case" => "target_language", "lemma" => "llevar",
      "short_gloss" => { "disambiguator" => "transportar algo", "translation" => "carry" },
      "meaning" => { "target_language_version" => { "primary_meaning" => "Mover algo de un lugar a otro.",
                                                     "example_sentences" => [ { "sentence" => "Hay que llevar agua." } ] } } })
    card = role.flashcards.create!(captured_term: term, ai_response: search, card_type: "definition", front: "transportar algo", back: "llevar",
                                   extra: { "hint" => "carry" })

    get "/estudiar"
    # la traducción ya no va bajo el frente de una Definición: es la pista 2
    expect(response.body).not_to include("(carry)")
    expect(response.body).to include("Hint", "Another hint", "Full meaning", "Mover algo de un lugar a otro.", "Hay que ___ agua.",
                                     'data-qualities="wrong hard good"', 'data-qualities="wrong hard"', 'name="hints_used"')

    patch "/estudiar/#{card.id}", params: { quality: "easy", hints_used: 3 }
    repetition = card.repetitions.last
    expect([ repetition.quality, repetition.hints_used ]).to eq([ 2, 3 ]) # Fácil → Apenas acerté
  end

  it "la fuente de la carta muestra las etiquetas de uso" do
    data = AiDictionary.test_data("pedo").merge("register" => %w[vulgar slang], "region" => "México", "understood_by" => "many")
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/buscar", params: { word: "pedo", context: "Estaba bien pedo.", mode: "meaning" }
    term = CapturedTerm.last
    post "/terminos/#{term.id}/carta", params: { card_type: "definition", front: "pedo", back: "drunk" }

    get "/cartas/#{Flashcard.last.id}/fuente"
    expect(response.body).to include("⚠ Vulgar", "Slang", "México", "in México, most understand it, not all", "significado de prueba")
  end

  it "una palabra que no está en los diccionarios lleva la etiqueta No estándar, con su región" do
    data = AiDictionary.test_data("duelar").merge("register" => %w[non_standard], "region" => "Río de la Plata")
    allow(AiDictionary).to receive(:test_data).and_return(data)
    post "/buscar", params: { word: "duelando", context: "Está duelando una gran parte de su vida.", mode: "meaning" }
    follow_redirect!
    expect(response.body).to include("Non-standard", "📍 Río de la Plata")
  end

  it "?focus=context (Atajo de iOS) pre-llena la palabra y pone el cursor en la oración, sin buscar" do
    get "/", params: { word: "give up", focus: "context" }
    form = Nokogiri::HTML(response.body)
    expect(form.at_css("input[name=word]")["value"]).to eq("give up")
    expect(form.at_css("input[name=word]")["autofocus"]).to be_nil
    expect(form.at_css("textarea[name=context]")["autofocus"]).to eq("autofocus")
    expect(form.at_css("form[data-search-go-value]")["data-search-go-value"]).to eq("false")

    get "/", params: { word: "give up" }
    expect(Nokogiri::HTML(response.body).at_css("textarea[name=context]")["autofocus"]).to be_nil
  end

  it "una búsqueda fallida vuelve al formulario con lo escrito, sin la oración en la URL y con su contenido" do
    allow(AiDictionary).to receive(:lookup).and_raise(AiDictionary::Error, "boom")
    song = create(:content, user: user, language: role.language, body: "Me llevé tu corazón.")
    post "/buscar", params: { word: "llevar", context: "Me llevé tu corazón.", mode: "meaning", contenido: song.id }
    expect(response).to have_http_status(:unprocessable_content) # no redirige: nada en la URL
    form = Nokogiri::HTML(response.body)
    expect(form.at_css("input[name=word]")["value"]).to eq("llevar")
    expect(form.at_css("textarea[name=context]").text.strip).to eq("Me llevé tu corazón.")
    expect(form.at_css("input[type=hidden][name=contenido]")["value"]).to eq(song.id.to_s) # reintentar guarda de dónde salió
    expect(response.body).to include("aidict-error")

    # con el stream: el formulario vuelve a abrirse con lo mismo (la cabeza ya se había mostrado)
    allow(AiDictionary).to receive(:lookup) { |**, &block| block&.call({ "unit" => "llevar" }); raise AiDictionary::Error, "boom" }
    post "/buscar/vivo", params: { word: "llevar", context: "Me llevé tu corazón.", mode: "meaning", contenido: song.id }
    expect(Nokogiri::HTML(response.body.scan(%r{<template>(.*?)</template>}m).flatten.join).at_css("input[name=contenido]")["value"]).to eq(song.id.to_s)
  end

  it "fijar el nivel recalcula el veredicto" do
    patch "/nivel", params: { fluency_level: 2, back: "/lista" }
    expect(role.reload.fluency_level).to eq(2)
    expect(response).to redirect_to("/lista")
  end

  describe "idioma de la interfaz" do
    it "sigue el idioma nativo (inglés aquí)" do
      get "/lista"
      expect(response.body).to include('lang="en"', "My list", "My level in", "A few words show up far more")
    end

    it "un nativo de español la ve en español" do
      user.user_languages.find_by(native: true).update!(language: create(:language, :español))
      get "/lista"
      expect(response.body).to include('lang="es"', "Mi lista", "Mi nivel en")
    end

    it "un nativo de francés la ve en francés" do
      user.user_languages.find_by(native: true).update!(language: create(:language, :francés))
      get "/lista"
      expect(response.body).to include('lang="fr"', "Ma liste", "Mon niveau en")
    end

    it "?locale= la cambia y se queda en una cookie" do
      get "/lista", params: { locale: "es" }
      expect(response.body).to include("Mi lista")
      # el selector dice qué cambia y marca el actual
      expect(response.body).to include("Idioma de la interfaz:", '<span class="aidict-locale-switch-current" aria-current="true">Español</span>')
      get "/estudiar"
      expect(response.body).to include("Terminaste por hoy")
      # el selector está al pie de todas las páginas, no solo en la lista
      expect(response.body).to include("Idioma de la interfaz:")
      get "/"
      expect(response.body).to include("Idioma de la interfaz:")
    end

    it "sin sesión usa el idioma del navegador" do
      delete "/salir"
      get "/entrar", headers: { "Accept-Language" => "en-US,en;q=0.9" }
      expect(response.body).to include("Log in")
      get "/entrar", headers: { "Accept-Language" => "es-MX,es;q=0.9" }
      expect(response.body).to include("Entrar")
    end
  end

  it "editar una carta no toca su calendario" do
    card = role.flashcards.create!(card_type: :definition, front: "a", back: "b")
    expect { patch "/cartas/#{card.id}", params: { front: "nuevo", back: "b" } }
      .not_to(change { card.reload.next_action_date })
    expect(card.front).to eq("nuevo")
  end

  it "borrar una carta (desde Editar carta): se va con sus repasos; la última de su entrada la devuelve a la lista" do
    term = role.captured_terms.create!(term: "llevar", state: :learned)
    first = role.flashcards.create!(card_type: :definition, front: "a", back: "llevar", captured_term: term)
    second = role.flashcards.create!(card_type: :term_translation, front: "to carry", back: "llevar", captured_term: term)
    first.repetitions.create!(quality: 3)

    get "/cartas/#{first.id}/editar"
    expect(response.body).to include("Delete card", "Delete this card?")

    expect { delete "/cartas/#{first.id}" }.to change(Flashcard, :count).by(-1).and change(FlashcardRepetition, :count).by(-1)
    expect(response).to redirect_to("/estudiar")
    expect(flash[:notice]).to eq("Card deleted from your deck: “llevar”")
    expect(term.reload).to be_state_learned # le queda otra carta

    delete "/cartas/#{second.id}"
    expect(term.reload).to be_state_on_list # era la última: vuelve a la lista

    # de otra persona (el factory sin user toma User.first, que es quien entra: sería suya, en otro idioma activo)
    other = create(:user_language, :student, user: create(:user)).flashcards.create!(card_type: :definition, front: "x", back: "y")
    delete "/cartas/#{other.id}"
    expect(response).to have_http_status(:not_found) # solo las tuyas
    expect(other.reload).to be_present
  end
end
