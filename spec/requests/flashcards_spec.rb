require 'rails_helper'

RSpec.describe 'FlashcardsController', type: :request do
  let(:language_role) { create(:user_language, :student) }
  let(:headers) { valid_headers }
  let!(:user) { language_role.user }

  before do
    user.user_languages.create!(native: true, language_id: create(:language, :inglés).id)
  end

  # otro rol del mismo usuario: sirve para probar que todo está scopeado al rol ACTIVO,
  # (los datos viven en usuario + idioma: ver UserLanguage)
  def otro_rol
    UserLanguage.create!(user: user, language: create(:language, :italiano), native: false, active: false)
  end

  # crea una entrada de la lista con su definición inicial, como la dejaría una búsqueda real
  def captured_with(data, term: 'amortiguado')
    ct = language_role.captured_terms.create!(term: term, state: :on_list, priority_score: 70)
    ct.ai_responses.create!(question: nil, response_json: data, meta: {})
    ct
  end

  let(:target_data) do
    {
      'detected_case' => 'target_language',
      'short_gloss' => { 'disambiguator' => 'de sonido apagado, sin claridad',
                         'translation' => 'muffled, dull' },
      'meaning' => {
        'target_language_version' => {
          'primary_meaning' => 'que suena apagado',
          'example_sentences' => [
            { 'sentence' => 'Se oían voces amortiguadas.', 'translation' => 'Muffled voices could be heard.' }
          ]
        }
      }
    }
  end

  describe 'GET /api/v1/captured_terms/:id/flashcard_candidates' do
    it 'la Definición tapa la palabra si el significado la usa, y sin significado usa la seña' do
      front = lambda do |meaning|
        data = target_data.deep_dup
        data['meaning']['target_language_version']['primary_meaning'] = meaning
        get "/api/v1/captured_terms/#{captured_with(data).id}/flashcard_candidates", headers: headers
        json[:candidates][0][:front]
      end

      expect(front.call('Un sonido amortiguado se oye poco.')).to eq('Un sonido ___ se oye poco.')
      expect(front.call(nil)).to eq('de sonido apagado, sin claridad')
    end

    it 'propone las 3 cartas cuando el término está en idioma meta' do
      ct = captured_with(target_data)

      get "/api/v1/captured_terms/#{ct.id}/flashcard_candidates", headers: headers

      expect(response).to have_http_status(:ok)
      types = json[:candidates].map { |c| c[:card_type] }
      expect(types).to eq(%w[definition term_translation phrase_translation])

      definition = json[:candidates][0]
      # el frente es el significado completo, NUNCA la palabra meta — son cartas de producción
      expect(definition[:front]).to eq('que suena apagado')
      expect(definition[:back]).to eq('amortiguado')
      # la traducción ya no va en el frente: es la primera pista al estudiar (CardHints)
      expect(definition[:extra]).to eq({})

      expect(json[:candidates][1][:front]).to eq('muffled, dull')
      expect(json[:candidates][1][:back]).to eq('amortiguado')

      # frase: frente en nativo, dorso en meta
      expect(json[:candidates][2][:front]).to eq('Muffled voices could be heard.')
      expect(json[:candidates][2][:back]).to eq('Se oían voces amortiguadas.')
    end

    it 'una oración entera (lemma null) da solo la carta de traducción, nunca la nota de la IA de frente' do
      data = target_data.merge('lemma' => nil,
                               'short_gloss' => { 'disambiguator' => 'a full sentence, not a dictionary entry',
                                                  'translation' => 'No vine preparado.' })

      get "/api/v1/captured_terms/#{captured_with(data, term: 'I didn’t come prepared').id}/flashcard_candidates", headers: headers

      term = CapturedTerm.last
      expect(json[:candidates]).to eq([ { card_type: 'phrase_translation', front: 'No vine preparado.',
                                          back: 'I didn’t come prepared', extra: {}, response_id: term.ai_responses.sole.id } ])
    end

    it 'prefiere un ejemplo que contenga el término' do
      data = target_data.deep_dup
      data['meaning']['target_language_version']['example_sentences'] = [
        { 'sentence' => 'No se oía nada.', 'translation' => 'Nothing could be heard.' },
        { 'sentence' => 'Un ruido amortiguado.', 'translation' => 'A muffled noise.' }
      ]

      get "/api/v1/captured_terms/#{captured_with(data).id}/flashcard_candidates", headers: headers

      expect(json[:candidates].last[:back]).to eq('Un ruido amortiguado.')
    end

    it 'entre los ejemplos con el término, elige el más corto' do
      data = target_data.deep_dup
      data['meaning']['target_language_version']['example_sentences'] = [
        { 'sentence' => 'Se oían voces amortiguadas a través de la pared del fondo.',
          'translation' => 'Muffled voices could be heard through the far wall.' },
        { 'sentence' => 'Un ruido amortiguado.', 'translation' => 'A muffled noise.' },
        { 'sentence' => 'El sonido llegaba amortiguado por la distancia.',
          'translation' => 'The sound arrived muffled by the distance.' }
      ]

      get "/api/v1/captured_terms/#{captured_with(data).id}/flashcard_candidates", headers: headers

      expect(json[:candidates].last[:back]).to eq('Un ruido amortiguado.')
      expect(json[:candidates].last[:front]).to eq('A muffled noise.')
    end

    it 'en dirección nativa propone una carta por opción, en orden, con la traducción de la opción al frente' do
      data = {
        'detected_case' => 'native_language',
        'translation_options' => [
          { 'target_phrase' => 'echar de menos', 'native_translation' => 'to miss (someone)', 'usage_note_native_lang' => 'most common in Spain' },
          { 'target_phrase' => 'extrañar', 'native_translation' => '', 'usage_note_native_lang' => 'Latin America' }
        ]
      }

      get "/api/v1/captured_terms/#{captured_with(data, term: 'to miss').id}/flashcard_candidates",
          headers: headers

      expect(json[:candidates].map { |c| c.values_at(:card_type, :front, :back) }).to eq(
        [ [ 'term_translation', 'to miss', 'echar de menos' ], [ 'term_translation', 'to miss', 'extrañar' ] ] # frente = lo buscado, no la traducción de vuelta
      )
      expect(json[:candidates][0][:extra]).to eq(hint: 'most common in Spain', option: 'echar de menos')
    end

    it 'en dirección nativa con oración: la de tu oración primero (candidates[i] = opción i), solo la frase al final' do
      data = {
        'detected_case' => 'native_language',
        'translation_options' => [
          { 'target_phrase' => 'cualquier día de estos', 'native_translation' => 'any of these days',
            'usage_note_native_lang' => 'Colloquial', 'sentence_in_target' => 'Debería llegar cualquier día de estos.' },
          { 'target_phrase' => 'pronto', 'native_translation' => 'soon', 'usage_note_native_lang' => '', 'sentence_in_target' => '' }
        ]
      }
      ct = captured_with(data, term: 'any day now')
      ct.ai_responses.first.update!(meta: { 'context_sentence' => 'It should arrive any day now. ' })

      get "/api/v1/captured_terms/#{ct.id}/flashcard_candidates", headers: headers

      expect(json[:candidates].map { |c| c.values_at(:card_type, :front, :back, :extra, :option) }).to eq(
        [ [ 'phrase_translation', 'It should arrive any day now.', 'Debería llegar cualquier día de estos.',
            { hint: 'Colloquial', option: 'cualquier día de estos' }, 0 ],
          [ 'term_translation', 'any day now', 'pronto', { option: 'pronto' }, 1 ], # sin oración en meta, la de antes
          # la alternativa, al final: la extensión vieja crea candidates[i] para la opción i
          [ 'term_translation', 'any day now', 'cualquier día de estos',
            { hint: 'Colloquial', option: 'cualquier día de estos' }, 0 ] ]
      )
    end

    # Paco, 24/11: dos búsquedas de "esperar con ansias" dieron opciones distintas; la extensión
    # mostraba la 2.ª y "Añadir al mazo" en su opción 2 armaba la carta con la opción 2 de la 1.ª.
    context 'con dos búsquedas de la misma frase' do
      let(:first_answer) do
        { 'detected_case' => 'native_language',
          'translation_options' => [
            { 'target_phrase' => 'I look forward to', 'native_translation' => 'espero con ilusión' },
            { 'target_phrase' => "I'm really looking forward to", 'native_translation' => 'tengo muchas ganas de' }
          ] }
      end
      let(:second_answer) do
        { 'detected_case' => 'native_language',
          'translation_options' => [
            { 'target_phrase' => "I'm looking forward to", 'native_translation' => 'tengo muchas ganas de que llegue' },
            { 'target_phrase' => "I can't wait for", 'native_translation' => 'no puedo esperar a que llegue' }
          ] }
      end
      let!(:ct) { captured_with(first_answer, term: 'esperar con ansias') }
      let!(:second) { ct.ai_responses.create!(question: nil, response_json: second_answer, meta: {}, created_at: 1.second.from_now) }

      it 'con response_id, las cartas salen de la respuesta que se ve' do
        get "/api/v1/captured_terms/#{ct.id}/flashcard_candidates?response_id=#{second.id}", headers: headers

        option = json[:candidates].find { |c| c[:option] == 1 }
        expect(option.values_at(:front, :back)).to eq([ 'esperar con ansias', "I can't wait for" ]) # frente = lo buscado (#79)
      end

      it 'sin response_id, de la primera; con uno que no es de aquí, ninguna en vez de las de otra' do
        ajena = captured_with(second_answer, term: 'otra').ai_responses.first

        get "/api/v1/captured_terms/#{ct.id}/flashcard_candidates?response_id=#{ajena.id}", headers: headers
        expect(response).to have_http_status(:not_found)
        expect(json[:error]).to eq(I18n.t('api.search_gone'))

        get "/api/v1/captured_terms/#{ct.id}/flashcard_candidates", headers: headers
        expect(json[:candidates].find { |c| c[:option] == 1 }[:back]).to eq("I'm really looking forward to")
      end
    end

    it 'no propone nada si el término no se reconoció' do
      ct = captured_with({ 'detected_case' => 'unrecognizable' }, term: 'ndo la')

      get "/api/v1/captured_terms/#{ct.id}/flashcard_candidates", headers: headers

      expect(json[:candidates]).to eq([])
    end

    it 'devuelve 404 para una entrada de otro rol' do
      otro = otro_rol.captured_terms.create!(term: 'ajeno', state: :on_list)

      get "/api/v1/captured_terms/#{otro.id}/flashcard_candidates", headers: headers

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST /api/v1/flashcards' do
    it 'crea la carta, la deja lista para estudiar hoy y marca la entrada como learned' do
      ct = captured_with(target_data)

      post '/api/v1/flashcards',
           params: { captured_term_id: ct.id, card_type: 'definition',
                     front: 'de sonido apagado', back: 'amortiguado', extra: { hint: 'muffled' } },
           headers: headers

      expect(response).to have_http_status(:ok)
      card = Flashcard.last
      expect([card.user_id, card.language_id]).to eq([user.id, language_role.language_id])
      expect(card.card_type).to eq('definition')
      expect(card.captured_term_id).to eq(ct.id)
      expect(card.extra['hint']).to eq('muffled')
      expect(ct.reload.state).to eq('learned')

      # arranca en el estado inicial del SRS y vence de inmediato
      expect(card).to be_srs_learning
      expect(card.step).to eq(0)
      expect(card.stability).to be_nil
      expect(card.interval).to eq(0)
      expect(card.next_action_date).to be_present
      expect(Flashcard.due).to include(card)
    end

    it 'guarda la nota en la entrada, no en la carta; sin el param no la toca' do
      ct = captured_with(target_data)
      ct.update!(note: 'vieja')

      post '/api/v1/flashcards', params: { captured_term_id: ct.id, card_type: 'definition', front: 'a', back: 'b' },
                                 headers: headers
      expect(ct.reload.note).to eq('vieja')

      post '/api/v1/flashcards', params: { captured_term_id: ct.id, card_type: 'term_translation', front: 'c', back: 'd',
                                           note: '  suena a México  ' }, headers: headers
      expect(ct.reload.note).to eq('suena a México')
    end

    # Opción A (Michael, 23/12/2026): la carta guarda la oración y el contenido de la búsqueda de donde
    # salió, no los de la entrada. Sin oración, sin oración (nil es nil).
    it 'guarda la oración de la búsqueda de la candidata, no la de la entrada; sin contenido (la extensión busca fuera de Consumir)' do
      ct = captured_with(target_data)
      ct.update!(context: 'Primera oración.')
      ct.ai_responses.first.update!(meta: { 'context_sentence' => 'Primera oración.' })
      song = create(:content, user: user, language: language_role.language, body: 'Una canción.')
      second = ct.ai_responses.create!(question: nil, response_json: target_data, created_at: 1.minute.from_now,
                                       meta: { 'context_sentence' => 'La de la canción.' }, content: song)
      bare = ct.ai_responses.create!(question: nil, response_json: target_data, created_at: 2.minutes.from_now, meta: {})

      get "/api/v1/captured_terms/#{ct.id}/flashcard_candidates", params: { response_id: second.id }, headers: headers
      candidate = json[:candidates].first
      expect(candidate[:response_id]).to eq(second.id)

      post '/api/v1/flashcards', params: candidate.slice(:card_type, :front, :back, :response_id).merge(captured_term_id: ct.id), headers: headers
      # la respuesta salió de una canción, pero esta búsqueda no: la carta no es de la canción
      expect(Flashcard.last).to have_attributes(context: 'La de la canción.', content_id: nil)

      post '/api/v1/flashcards', params: { captured_term_id: ct.id, card_type: 'definition', front: 'a', back: 'b', response_id: bare.id }, headers: headers
      expect(Flashcard.last).to have_attributes(context: nil, content_id: nil) # no toma 'Primera oración.' de la entrada

      # una extensión vieja sin response_id: la primera búsqueda, como sus candidatas
      post '/api/v1/flashcards', params: { captured_term_id: ct.id, card_type: 'definition', front: 'a', back: 'b' }, headers: headers
      expect(Flashcard.last.context).to eq('Primera oración.')

      # una respuesta de otra entrada no cuenta, y no se pone otra en su lugar
      other = captured_with(target_data, term: 'otro')
      foreign = other.ai_responses.create!(question: nil, response_json: target_data, meta: { 'context_sentence' => 'Ajena.' }, content: song)
      post '/api/v1/flashcards', params: { captured_term_id: ct.id, card_type: 'definition', front: 'a', back: 'b', response_id: foreign.id }, headers: headers
      expect(Flashcard.last).to have_attributes(context: nil, content_id: nil, ai_response_id: nil)
    end

    it 'rechaza un card_type inválido' do
      post '/api/v1/flashcards',
           params: { card_type: 'imagen', front: 'a', back: 'b' }, headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(Flashcard.count).to eq(0)
    end

    it 'rechaza una carta sin frente' do
      post '/api/v1/flashcards',
           params: { card_type: 'definition', back: 'amortiguado' }, headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'GET /api/v1/flashcards/due' do
    # "hoy" depende de la hora: a mediodía, "+10 min" y "hace 1 h" siguen siendo hoy
    around { |example| travel_to(Time.current.noon) { example.run } }

    it 'devuelve la cola del día, más vencidas primero' do
      vieja = language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b',
                                               next_action_date: 3.days.ago)
      reciente = language_role.flashcards.create!(card_type: 'definition', front: 'c', back: 'd',
                                                  next_action_date: 1.hour.ago)
      language_role.flashcards.create!(card_type: 'definition', front: 'e', back: 'f',
                                       state: :review, next_action_date: 2.days.from_now)

      get '/api/v1/flashcards/due', headers: headers

      expect(json[:flashcards].map { |f| f[:id] }).to eq([vieja.id, reciente.id])
      expect(json[:remaining]).to eq(2) # la de pasado mañana no cuenta
    end

    it 'una carta en aprendizaje agendada dentro de hoy sigue en la cola' do
      # el caso de "le doy Bien, salgo y vuelvo a los 2 minutos": no debe desaparecer,
      # porque el horizonte es el fin del día, no "ahora"
      aprendiendo = language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b',
                                                     step: 1, next_action_date: 10.minutes.from_now)

      get '/api/v1/flashcards/due', headers: headers

      expect(json[:flashcards].map { |f| f[:id] }).to eq([aprendiendo.id])
    end

    it 'cuenta como terminadas hoy las estudiadas hoy que ya salieron del día' do
      language_role.flashcards.create!(card_type: 'definition', front: 'graduada', back: 'b',
                                       state: :review, last_action_date: 1.hour.ago,
                                       next_action_date: 2.days.from_now)
      language_role.flashcards.create!(card_type: 'definition', front: 'pendiente', back: 'b',
                                       next_action_date: 1.hour.ago)

      get '/api/v1/flashcards/due', headers: headers

      expect(json[:remaining]).to eq(1)
      expect(json[:finished_today]).to eq(1)
    end

    it 'devuelve el progreso del día, como la barra de /estudiar, y los puntitos de cada carta' do
      card = language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b')
      language_role.flashcards.create!(card_type: 'definition', front: 'c', back: 'd')
      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'good' }, headers: headers

      get '/api/v1/flashcards/due', headers: headers

      expect(json[:progress]).to eq(total: 2, done: 0, one_left: 1, two_left: 0, unseen: 1)
      expect(json[:flashcards].map { |f| [f[:front], f[:steps_left]] }).to contain_exactly(['a', 1], ['c', 2])
    end

    it 'devuelve la cola vacía cuando no hay nada por estudiar' do
      language_role.flashcards.create!(card_type: 'definition', front: 'graduada', back: 'b',
                                       state: :review, next_action_date: 2.days.from_now)

      get '/api/v1/flashcards/due', headers: headers

      expect(json[:flashcards]).to eq([])
      expect(json[:remaining]).to eq(0)
    end

    it 'el total del día no se mueve al estudiar: la carta solo pasa de pendiente a terminada' do
      card = language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b',
                                              step: 1) # último paso de aprendizaje: un acierto la gradúa

      get '/api/v1/flashcards/due', headers: headers
      antes = json[:remaining] + json[:finished_today]

      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'good' }, headers: headers
      get '/api/v1/flashcards/due', headers: headers

      expect(json[:remaining] + json[:finished_today]).to eq(antes)
      expect(json[:remaining]).to eq(0)
      expect(json[:finished_today]).to eq(1)
    end
  end

  describe 'PUT /api/v1/flashcards/:id/study' do
    let(:card) do
      language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b')
    end

    it 'avanza el SRS y agenda la siguiente repetición' do
      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'good' }, headers: headers

      expect(response).to have_http_status(:ok)
      card.reload
      expect(card).to be_srs_learning
      expect(card.step).to eq(1) # paso 1 (1 min) => paso 2 (10 min)
      expect(card.stability).to be_within(1e-4).of(2.3065) # la inicial de FSRS para Bien
      expect(card.repetition_streak).to eq(1)
      expect(card.last_action_quality).to eq(3)
      expect(card.repetitions.last.quality).to eq(3)
    end

    it 'una carta sin graduar vuelve en minutos' do
      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'good' }, headers: headers

      expect(card.reload.next_action_date).to be_within(1.minute).of(10.minutes.from_now)
    end

    it 'al graduarse se va a días' do
      card.update!(step: 1)

      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'good' }, headers: headers

      card.reload
      expect(card).to be_srs_review
      expect(card.step).to be_nil
      expect(card.interval).to eq(2)
      expect(card.next_action_date).to be_within(1.minute).of(48.hours.from_now) # 48 h exactas, aunque haya cambio de horario
    end

    it 'una graduada que se falla pasa a reaprendizaje y vuelve en 10 min' do
      card.update!(state: :review, step: nil, stability: 20, difficulty: 5, last_action_date: 20.days.ago,
                   next_action_date: Time.current)

      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'wrong' }, headers: headers

      card.reload
      expect(card).to be_srs_relearning
      expect(card.stability).to be < 20
      expect(card.repetition_streak).to eq(-1)
      expect(card.next_action_date).to be_within(1.minute).of(10.minutes.from_now)
    end

    it 'una graduada va al día menos cargado del rango del fuzz (load balancer)' do
      card.update!(state: :review, step: nil, stability: 10, difficulty: 5, last_action_date: 10.days.ago,
                   next_action_date: Time.current)
      dias = Fsrs.fuzz_range(32) # Bien con S=10 a los 10 días → 32 días (28..36)
      libre = dias.first + 2
      (Range.new(*dias).to_a - [ libre ]).each do |d|
        language_role.flashcards.create!(card_type: 'definition', front: 'x', back: 'y', state: :review,
                                         next_action_date: d.days.from_now)
      end

      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'good' }, headers: headers

      expect((card.reload.next_action_date.to_date - Date.current).to_i).to eq(libre)
    end

    it 'el log del repaso guarda el planificador, el estado previo, la R predicha y la memoria nueva' do
      card.update!(state: :review, step: nil, stability: 10, difficulty: 5, last_action_date: 10.days.ago,
                   next_action_date: Time.current)

      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'good' }, headers: headers

      rep = card.repetitions.last
      card.reload
      expect(rep.scheduler).to eq(Fsrs::SCHEDULER)
      expect(rep).to be_before_review # el estado ANTES del repaso
      expect(rep.retrievability).to be_within(0.005).of(0.9) # S = 10 a los 10 días
      expect([ rep.stability, rep.difficulty ]).to eq([ card.stability, card.difficulty ])
    end

    it 'registra los días de atraso de una graduada' do
      card.update!(state: :review, step: nil, stability: 5, difficulty: 5, last_action_date: 8.days.ago,
                   next_action_date: 3.days.ago)

      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'good' }, headers: headers

      expect(card.repetitions.last.days_late).to eq(3)
    end

    it 'con hints_used topa la nota como la web (CardHints) y lo guarda' do
      ct = captured_with(target_data)
      hinted = language_role.flashcards.create!(captured_term: ct, ai_response: ct.ai_responses.first, card_type: 'definition',
                                                front: 'de sonido apagado, sin claridad', back: 'amortiguado')
      put "/api/v1/flashcards/#{hinted.id}/study", params: { quality: 'easy', hints_used: 1 }, headers: headers

      expect(hinted.repetitions.last.attributes.slice('quality', 'hints_used')).to eq('quality' => 3, 'hints_used' => 1)
    end

    it 'rechaza una calidad desconocida' do
      put "/api/v1/flashcards/#{card.id}/study", params: { quality: 'mas o menos' }, headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'contexto original en la carta' do
    it 'la oración de la carta viaja en el payload de estudio, no detrás del "Ver más"' do
      ct = captured_with(target_data)
      ct.update!(context: 'La oración de la primera búsqueda.')
      language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b',
                                       captured_term: ct, context: 'Me senté en el banco del parque a esperarla.')

      get '/api/v1/flashcards/due', headers: headers

      expect(json[:flashcards][0][:context]).to eq('Me senté en el banco del parque a esperarla.')
    end

    it 'trae la nota de la entrada (la comparten todas sus cartas)' do
      ct = captured_with(target_data)
      ct.update!(note: 'no confundir con apagado')
      language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b', captured_term: ct)

      get '/api/v1/flashcards/due', headers: headers

      expect(json[:flashcards][0][:note]).to eq('no confundir con apagado')
    end

    it 'viene null si la carta no salió de la lista' do
      language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b')

      get '/api/v1/flashcards/due', headers: headers

      expect(json[:flashcards][0][:context]).to be_nil
    end
  end

  describe 'study_buttons (qué botones pinta la UI y a cuánto empujan)' do
    let(:card) do
      language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b')
    end

    it 'en una carta nueva ofrece los cuatro: tres dentro de la sesión y Fácil a días' do
      card

      get '/api/v1/flashcards/due', headers: headers

      botones = json[:flashcards][0][:study_buttons]
      expect(botones).to eq(wrong: '1 min', hard: '6 min', good: '10 min', easy: '8 días')
    end

    it 'en el último paso de aprendizaje, Bien ya empuja a días' do
      card.update!(step: 1, stability: 2.3065, difficulty: 2.1181, last_action_date: 10.minutes.ago)

      get '/api/v1/flashcards/due', headers: headers

      botones = json[:flashcards][0][:study_buttons]
      expect(botones[:wrong]).to eq('1 min') # fallar siempre devuelve a la sesión
      expect(botones[:good]).to eq('2 días')
    end

    it 'ya graduada: Mal vuelve a la sesión y el resto crece con la nota' do
      card.update!(state: :review, step: nil, stability: 3, difficulty: 5, last_action_date: 3.days.ago)

      get '/api/v1/flashcards/due', headers: headers

      botones = json[:flashcards][0][:study_buttons]
      expect(botones[:wrong]).to eq('10 min')
      dias = %i[hard good easy].map { |k| botones[k].to_i }
      expect(dias).to eq(dias.sort)
      expect(dias.uniq.size).to eq(3)
    end
  end

  describe 'GET /api/v1/flashcards/:id/source' do
    it 'devuelve la definición completa del término de origen (el "Ver más" del dorso)' do
      ct = captured_with(target_data)
      card = language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b',
                                              captured_term: ct, ai_response: ct.ai_responses.first)

      get "/api/v1/flashcards/#{card.id}/source", headers: headers

      expect(json[:captured_term][:term]).to eq('amortiguado')
      expect(json[:response][:short_gloss][:translation]).to eq('muffled, dull')
    end

    it 'devuelve null si la carta no viene de la lista' do
      card = language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b')

      get "/api/v1/flashcards/#{card.id}/source", headers: headers

      expect(json[:captured_term]).to be_nil
      expect(json[:response]).to be_nil
    end
  end

  describe 'GET /api/v1/flashcards' do
    it 'solo devuelve las cartas del rol activo' do
      language_role.flashcards.create!(card_type: 'definition', front: 'mía', back: 'b')
      otro_rol.flashcards.create!(card_type: 'definition', front: 'ajena', back: 'b')

      get '/api/v1/flashcards', headers: headers

      expect(json[:flashcards].map { |f| f[:front] }).to eq(['mía'])
      expect(json[:due_count]).to eq(1)
    end
  end

  describe 'PUT /api/v1/flashcards/:id (editar a mano)' do
    let(:card) do
      language_role.flashcards.create!(card_type: 'definition', front: 'texto malo', back: 'banco')
    end

    it 'actualiza el texto sin tocar el calendario SRS' do
      card.update!(state: :review, step: nil, interval: 30, stability: 30, repetition_streak: 7,
                   next_action_date: 20.days.from_now)
      antes = card.next_action_date

      put "/api/v1/flashcards/#{card.id}",
          params: { front: 'asiento largo en un lugar público' }, headers: headers

      expect(response).to have_http_status(:ok)
      card.reload
      expect(card.front).to eq('asiento largo en un lugar público')
      expect(card.back).to eq('banco') # lo que no se manda no se toca
      # corregir un texto mal redactado no debe reiniciar una carta que ya llevas meses repasando
      expect(card).to be_srs_review
      expect(card.interval).to eq(30)
      expect(card.repetition_streak).to eq(7)
      expect(card.next_action_date).to be_within(1.second).of(antes)
    end

    it 'permite cambiar frente y dorso a la vez' do
      put "/api/v1/flashcards/#{card.id}",
          params: { front: 'nuevo frente', back: 'nuevo dorso' }, headers: headers

      card.reload
      expect(card.front).to eq('nuevo frente')
      expect(card.back).to eq('nuevo dorso')
    end

    it 'rechaza dejar el frente vacío' do
      put "/api/v1/flashcards/#{card.id}", params: { front: '' }, headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(card.reload.front).to eq('texto malo')
    end

    it 'rechaza una petición sin nada que cambiar' do
      put "/api/v1/flashcards/#{card.id}", params: {}, headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'devuelve 404 para una carta de otro rol' do
      ajena = otro_rol.flashcards.create!(card_type: 'definition', front: 'a', back: 'b')

      put "/api/v1/flashcards/#{ajena.id}", params: { front: 'hackeado' }, headers: headers

      expect(response).to have_http_status(:not_found)
      expect(ajena.reload.front).to eq('a')
    end
  end

  describe 'DELETE /api/v1/flashcards/:id' do
    it 'borra la carta pero no la entrada: sin cartas, vuelve a la lista' do
      ct = captured_with(target_data)
      card = language_role.flashcards.create!(card_type: 'definition', front: 'a', back: 'b',
                                              captured_term: ct)
      ct.update!(state: :learned) # como la deja crear una carta

      delete "/api/v1/flashcards/#{card.id}", headers: headers

      expect(Flashcard.count).to eq(0)
      expect(CapturedTerm.find_by(id: ct.id)).to be_present
      expect(ct.reload).to be_state_on_list # sin cartas, vuelve a la lista
    end
  end
  describe "carta propia (la extensión)" do
    it "POST /api/v1/flashcards/review devuelve la revisión de Coco; crear es POST /flashcards con card_type custom" do
      post "/api/v1/flashcards/review", params: { front: "I'm hungry", back: "Tengo hambre", hint: "", note: "" }, headers: headers
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to include("ok" => true, "card" => include("back" => "Tengo hambre", "hint" => nil))

      post "/api/v1/flashcards", params: { card_type: "custom", front: "I'm hungry", back: "Tengo hambre",
                                          extra: { hint: "tener", note: "de un chat" } }, headers: headers
      card = JSON.parse(response.body)["flashcard"]
      expect(card).to include("card_type" => "custom", "captured_term_id" => nil, "note" => "de un chat")
      expect(card["extra"]["review"]).to eq("checked" => false,
                                            "first_saved" => { "front" => "I'm hungry", "back" => "Tengo hambre", "hint" => "tener", "note" => "de un chat" })
    end

    it "la historia de la carta: el borrador lo manda la extensión; first_saved y prompt_version, el servidor" do
      review = { ok: false, reason: "x", suggested: { front: "I'm hungry", back: "Tengo hambre" }, chosen: "coco",
                 draft: { front: "I'm hungry", back: "Tengo hambe" }, first_saved: { front: "falso" }, prompt_version: 99 }
      post "/api/v1/flashcards", params: { card_type: "custom", front: "I'm hungry", back: "Tengo hambre", extra: { review: review } },
                                 headers: headers, as: :json
      history = Flashcard.find(JSON.parse(response.body)["flashcard"]["id"]).extra["review"]
      expect(history).to include("chosen" => "coco", "checked" => true, "prompt_version" => CardReview::PROMPT_VERSION,
                                 "draft" => { "front" => "I'm hungry", "back" => "Tengo hambe" },
                                 "first_saved" => { "front" => "I'm hungry", "back" => "Tengo hambre" })

      put "/api/v1/flashcards/#{Flashcard.last.id}", params: { back: "Tengo mucha hambre" }, headers: headers
      expect(Flashcard.last.extra["review"]["first_saved"]["back"]).to eq("Tengo hambre")
    end

    it "sin dorso, la revisión no corre" do
      post "/api/v1/flashcards/review", params: { front: "I'm hungry" }, headers: headers
      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
