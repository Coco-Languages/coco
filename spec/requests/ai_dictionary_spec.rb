require 'rails_helper'

RSpec.describe 'AiDictionaryController', type: :request do

  let(:language_role) { create(:user_language, :student) }
  let(:headers) { valid_headers }
  let!(:user) { language_role.user }

  before do
    user.user_languages.create!(native: true, language_id: create(:language, :inglés).id)
  end

  describe 'POST /api/v1/ai_dictionary/search' do
    it 'crea un CapturedTerm con su AiResponse inicial y devuelve la respuesta' do
      post '/api/v1/ai_dictionary/search',
           params: { word_or_phrase: 'llevar', context_sentence: 'Llevo dos horas esperando.' },
           headers: headers

      expect(response).to have_http_status(:ok)
      term = CapturedTerm.last
      expect(CapturedTerm.count).to eq(1)
      expect(term.term).to eq('llevar')
      expect(term.context).to eq('Llevo dos horas esperando.')
      expect([term.user_id, term.language_id]).to eq([user.id, language_role.language_id])
      expect(term.state).to eq('captured')
      expect(term.frequency_level).to eq(4)
      expect(term.translation).to eq('(sentido de prueba) test gloss for llevar')

      expect(term.ai_responses.count).to eq(1)
      ai_response = term.ai_responses.first
      expect(ai_response.question).to eq(nil)
      expect(ai_response.response_json['detected_case']).to eq('target_language')
      expect(ai_response.meta['model']).to eq('test-model')
      expect(ai_response.meta['usage']['input_tokens']).to eq(100)
      expect(ai_response.response_json).not_to have_key('usage') # meta va aparte, no ensucia el contenido

      expect(json[:captured_term][:id]).to eq(term.id)
      expect(json[:response][:frequency_level]).to eq(4)
      expect(json[:captured_term][:register]).to eq('neutral') # etiquetas de uso, a la vista junto al gloss
      expect(json[:captured_term][:registers]).to eq(['neutral']) # todas; `register` es la primera
      # el selector de la definición: cada idioma en el suyo (zh no tiene endónimo: su display_name)
      expect(json[:language_names]).to eq({ target: 'Mandarín', native: 'English' })
      expect(json[:language_codes]).to eq({ target: 'zh', native: 'en' }) # "¿cómo digo?" abre en el meta si la interfaz está en él
      expect(json[:captured_term]).to have_key(:region)
    end

    it 'los textos de la respuesta salen en el idioma de Accept-Language (español sin él)' do
      language_role.update!(fluency_level: 4)
      post '/api/v1/ai_dictionary/search', params: { word_or_phrase: 'llevar' }, headers: headers
      expect(json.dig(:captured_term, :recommendation, :reason)).to eq('Básica para tu nivel: es un hueco en tu mapa')

      post '/api/v1/ai_dictionary/search', params: { word_or_phrase: 'llevar' },
                                           headers: headers.merge('Accept-Language' => 'en-US,en;q=0.9')
      expect(json.dig(:captured_term, :recommendation, :reason)).to eq('Basic for your level: a gap in your map')

      get '/api/v1/my_languages', headers: headers.merge('Accept-Language' => 'en')
      expect(json[:language_roles].first[:name]).to eq('Mandarín') # sin traducción: el nombre guardado
    end

    it 'si ya es carta (learned), no hay veredicto: ni "Hueco en tu mapa" ni "Para después"' do
      language_role.update!(fluency_level: 4)
      post '/api/v1/ai_dictionary/search', params: { word_or_phrase: 'llevar' }, headers: headers
      expect(json.dig(:captured_term, :recommendation, :kind)).to eq('gap')

      CapturedTerm.find(json.dig(:captured_term, :id)).update!(state: :learned)
      post '/api/v1/ai_dictionary/search', params: { word_or_phrase: 'llevar' }, headers: headers
      expect(json.dig(:captured_term, :state)).to eq('learned')
      expect(json.dig(:captured_term, :recommendation)).to eq({ verdict: nil, reason: nil, kind: nil })
    end

    it 'cuando la unidad de significado difiere de lo buscado, guarda la locución en la lista' do
      data = AiDictionary.test_data('onda').merge('analyzed_unit' => 'qué onda', 'lemma' => 'qué onda')
      allow(AiDictionary).to receive(:lookup)
        .and_return(AiDictionary::Result.new(data, { 'model' => 'test-model' }))

      post '/api/v1/ai_dictionary/search',
           params: { word_or_phrase: 'onda', context_sentence: '¿Qué onda, wey?' },
           headers: headers

      term = CapturedTerm.last
      expect(term.term).to eq('qué onda')                                   # lo que hay que aprender
      expect(term.ai_responses.first.meta['searched_term']).to eq('onda')   # lo que se clickeó
    end

    describe 'deduplicación' do
      # sin oración, para que vayan a la misma entrada (sin acepción); la pista cambia la llave de
      # reciclaje, así que cada búsqueda llama al modelo
      def search(word, level, hint = '')
        data = AiDictionary.test_data(word).merge('frequency_level' => level)
        allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(data, { 'model' => 'test-model' }))
        post '/api/v1/ai_dictionary/search', params: { word_or_phrase: word, known_language_hint: hint }, headers: headers
      end

      it 'reusa la entrada existente y la primera banda gana' do
        search('aprovechar', 6, '')
        search('Aprovechar', 5, 'target') # el modelo baila ±1 banda entre llamadas

        expect(CapturedTerm.count).to eq(1)
        term = CapturedTerm.last
        expect(term.frequency_level).to eq(6)
        expect(term.ai_responses.count).to eq(2) # cada captura conserva su búsqueda
        expect(term.ai_responses.last.meta['searched_term']).to eq('Aprovechar')
        expect(json[:captured_term][:times_seen]).to eq(2)
        # la respuesta que se muestra es la de ESTA búsqueda: las cartas salen de ella
        expect(json[:response_id]).to eq(term.ai_responses.max_by(&:created_at).id)
      end

      it 'un re-clic en la misma búsqueda devuelve la respuesta que ya tenía' do
        search('aprovechar', 6)
        first_id = json[:response_id]
        post '/api/v1/ai_dictionary/search', params: { word_or_phrase: 'aprovechar' }, headers: headers # reciclada

        expect(first_id).to be_present
        expect(json[:response_id]).to eq(first_id)
      end

      it 'una entrada vieja sin etiquetas de uso las gana al volver a buscarla' do
        vieja = language_role.captured_terms.create!(term: 'no mames', frequency_level: 4)
        vieja.ai_responses.create!(question: nil, response_json: { 'detected_case' => 'target_language' })
        data = AiDictionary.test_data('no mames').merge('register' => 'vulgar', 'region' => 'México')
        allow(AiDictionary).to receive(:lookup).and_return(AiDictionary::Result.new(data, { 'model' => 'test-model' }))

        post '/api/v1/ai_dictionary/search', params: { word_or_phrase: 'no mames' }, headers: headers

        expect(json[:captured_term][:id]).to eq(vieja.id)
        expect(json[:captured_term][:register]).to eq('vulgar')
        expect(json[:captured_term][:registers]).to eq(['vulgar']) # las respuestas viejas lo traen como string
        expect(json[:captured_term][:region]).to eq('México')
      end

      it 'ignora signos y mayúsculas en los extremos' do
        search('qué onda', 4)
        search('¿Qué onda?', 4)

        expect(CapturedTerm.count).to eq(1)
        expect(CapturedTerm.last.term).to eq('qué onda')
      end

      it 'volver a topártela rescata una entrada descartada' do
        search('aprovechar', 6)
        CapturedTerm.last.update!(state: :discarded)
        search('aprovechar', 6)

        expect(CapturedTerm.last.state).to eq('captured')
      end

      it 'agregar a la lista no saca del mazo una entrada ya aprendida' do
        search('aprovechar', 6)
        term = CapturedTerm.last
        term.update!(state: :learned)

        put "/api/v1/captured_terms/#{term.id}/add_to_list", headers: headers

        expect(response).to have_http_status(:ok)
        expect(term.reload.state).to eq('learned')
      end
    end

    describe 'reciclaje de búsquedas' do

      def search(word, context, as: headers)
        post '/api/v1/ai_dictionary/search', params: { word_or_phrase: word, context_sentence: context }, headers: as
      end

      it 'misma palabra y mismo contexto: no vuelve a llamar a la IA ni cuenta otro encuentro' do
        expect(AiDictionary).to receive(:lookup).once.and_call_original

        search('llevar', 'Llevo dos horas esperando.')
        search('Llevar', '  llevo dos horas   esperando. ') # mayúsculas y espacios no cuentan

        expect(response).to have_http_status(:ok)
        term = CapturedTerm.last
        expect(term.ai_responses.count).to eq(1)
        expect(json[:captured_term][:times_seen]).to eq(1)
        expect(json[:response][:detected_case]).to eq('target_language')
      end

      # Paco, 24/11: Enter otra vez a los 5 s, con la primera esperando a la IA. La segunda espera
      # a la primera (SearchInFlight, por usuario + llave) y sale reciclada.
      it 'pasa por SearchInFlight con usuario + llave, así una idéntica en curso espera a la primera' do
        expect(SearchInFlight).to receive(:run).with([ user.id, kind_of(String) ]).twice.and_call_original

        search('llevar', 'Llevo dos horas esperando.')
        first_key = AiResponse.last.meta['lookup_key']
        search('llevar', 'Llevo dos horas esperando.')

        expect(SearchInFlight.running?([ user.id, first_key ])).to be(false) # se libera al terminar
        expect(AiResponse.count).to eq(1)
      end

      it 'contexto distinto: vuelve a preguntar (puede ser otro sentido)' do
        expect(AiDictionary).to receive(:lookup).twice.and_call_original

        search('banco', 'Me senté en el banco del parque.')
        search('banco', 'Fui al banco a sacar dinero.')

        expect(AiResponse.count).to eq(2)
      end

      it 'entre usuarios: la segunda persona recibe la respuesta guardada, en su propia entrada' do
        expect(AiDictionary).to receive(:lookup).once.and_call_original
        search('llevar', 'Llevo dos horas esperando.')

        otro = User.create!(name: 'otro', email: 'otro@gmail.com', password: 'holahola', password_confirmation: 'holahola')
        otro.user_languages.create!(active: true, native: false, language_id: language_role.language.id)
        otro.user_languages.create!(native: true, language: Language.find_by(code: 'en') || Language.where.not(id: language_role.language.id).first)
        search('llevar', 'Llevo dos horas esperando.', as: { 'Authorization' => "Bearer #{ApiToken.issue(otro)}" })

        expect(response).to have_http_status(:ok)
        expect(CapturedTerm.count).to eq(2)
        copia = CapturedTerm.last.ai_responses.first
        expect(copia.meta['recycled_from']).to eq(CapturedTerm.first.ai_responses.first.id)
      end
    end

    describe 'reciclaje sin oración, por lema' do
      def search(word)
        post '/api/v1/ai_dictionary/search', params: { word_or_phrase: word }, headers: headers
      end

      def answer(word, lemma, form_translation = '')
        data = AiDictionary.test_data(word).merge('lemma' => lemma, 'analyzed_unit' => word, 'form_translation' => form_translation)
        AiDictionary::Result.new(data, { 'model' => 'test-model' })
      end

      it 'otra forma del mismo lema reusa la respuesta, sin la traducción de la forma' do
        expect(AiDictionary).to receive(:lookup).once.and_return(answer('milagros', 'milagro', 'miracles'))
        search('milagros')
        search('Milagro')

        expect(response).to have_http_status(:ok)
        expect(CapturedTerm.count).to eq(1)
        primera, segunda = AiResponse.order(:id).to_a
        expect(segunda.meta['recycled_from']).to eq(primera.id)
        expect(segunda.response_json['form_translation']).to eq('')
        expect(segunda.response_json['analyzed_unit']).to eq('Milagro')
        expect(json[:captured_term][:times_seen]).to eq(2)
      end

      it 'con oración no recicla por lema' do
        expect(AiDictionary).to receive(:lookup).twice.and_return(answer('milagros', 'milagro'))
        search('milagros')
        post '/api/v1/ai_dictionary/search', params: { word_or_phrase: 'milagro', context_sentence: 'Fue un milagro.' }, headers: headers
        expect(AiResponse.order(:id).last.meta).not_to have_key('recycled_from')
      end

      it 'una forma de dos lemas vuelve a preguntar' do
        language = language_role.language
        Inflection.learn!('fui', Lemma.for!(language, 'ser'))
        Inflection.learn!('fui', Lemma.for!(language, 'ir'))
        expect(AiDictionary).to receive(:lookup).twice.and_return(answer('ir', 'ir'), answer('fui', 'ir', 'I went'))
        search('ir')
        search('fui') # ir o ser: no se sabe sin preguntar

        expect(AiResponse.order(:id).last.meta).not_to have_key('recycled_from')
      end
    end

    it 'requiere word_or_phrase' do
      post '/api/v1/ai_dictionary/search', params: { context_sentence: 'hola' }, headers: headers
      expect(response).to have_http_status(:unprocessable_content)
      expect(CapturedTerm.count).to eq(0)
    end
  end

  describe 'PUT /api/v1/captured_terms/:id/add_to_list y /discard' do
    let!(:term) { language_role.captured_terms.create!(term: 'llevar') }

    it 'pasa la captura a on_list' do
      put "/api/v1/captured_terms/#{term.id}/add_to_list", headers: headers
      expect(term.reload.state).to eq('on_list')
    end

    it 'descarta la captura' do
      put "/api/v1/captured_terms/#{term.id}/discard", headers: headers
      expect(term.reload.state).to eq('discarded')
    end

    it 'guarda la nota (vacía = sin nota) y la devuelve en la entrada' do
      put "/api/v1/captured_terms/#{term.id}/note", params: { note: 'ojo: también "llevar puesto"' }, headers: headers
      expect(json[:captured_term][:note]).to eq('ojo: también "llevar puesto"')

      put "/api/v1/captured_terms/#{term.id}/note", params: { note: ' ' }, headers: headers
      expect(term.reload.note).to be_nil
    end

    it 'no toca capturas de otro language_role' do
      other_user = User.create!(name: 'otro', email: 'otro@gmail.com', password: 'holahola', password_confirmation: 'holahola')
      other_role = other_user.user_languages.create!(active: true, native: false, language_id: language_role.language.id)
      other_term = other_role.captured_terms.create!(term: 'ajeno')
      put "/api/v1/captured_terms/#{other_term.id}/add_to_list", headers: headers
      expect(response).to have_http_status(:not_found)
      expect(other_term.reload.state).to eq('captured')
    end
  end

  # El selector de idioma de la extensión: capturar en otro idioma sin cambiar el rol activo
  # de la cuenta, que es lo que se llevaría por delante la sesión de la webapp.
  describe 'selector de idioma (language_role_id)' do
    let!(:otro_rol) { user.user_languages.create!(native: false, active: false, language: create(:language, :francés)) }

    it 'GET /api/v1/my_languages devuelve los roles de estudio, sin el nativo' do
      get '/api/v1/my_languages', headers: headers

      ids = json[:language_roles].map { |r| r[:id] }
      expect(ids).to match_array([language_role.id, otro_rol.id])
      expect(json[:language_roles].find { |r| r[:id] == language_role.id }[:active]).to eq(true)
    end

    it 'la búsqueda guarda el término en el rol pedido, no en el activo' do
      post '/api/v1/ai_dictionary/search',
           params: { word_or_phrase: 'llevar', language_role_id: otro_rol.id },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(CapturedTerm.last.language_id).to eq(otro_rol.language_id)
      expect(user.user_languages.find(language_role.id).active).to eq(true) # el idioma activo no se toca
    end

    it 'PUT /api/v1/my_languages/:id fija el nivel del usuario en ese idioma' do
      put "/api/v1/my_languages/#{otro_rol.id}", params: { fluency_level: 5 }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(otro_rol.reload.fluency_level).to eq(5)
    end

    it 'rechaza niveles fuera de 1-10' do
      put "/api/v1/my_languages/#{otro_rol.id}", params: { fluency_level: 11 }, headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(otro_rol.reload.fluency_level).to be_nil
    end

    it 'un idioma que no es del usuario cae a su idioma activo (la extensión puede traer un id viejo)' do
      ajeno = create(:user).user_languages.create!(native: false, active: true, language: create(:language, :italiano))

      post '/api/v1/ai_dictionary/search',
           params: { word_or_phrase: 'llevar', language_role_id: ajeno.id },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect([CapturedTerm.last.user_id, CapturedTerm.last.language_id]).to eq([user.id, language_role.language_id])
    end
  end

  describe 'GET /api/v1/captured_terms' do
    it 'devuelve solo las on_list, ordenadas por banda de frecuencia (la más básica primero) con nils al final' do
      rara   = language_role.captured_terms.create!(term: 'rara',   state: :on_list, frequency_level: 9)
      basica = language_role.captured_terms.create!(term: 'básica', state: :on_list, frequency_level: 2)
      sin_banda = language_role.captured_terms.create!(term: 'sin banda', state: :on_list)
      language_role.captured_terms.create!(term: 'solo capturado') # state: captured — no debe salir

      get '/api/v1/captured_terms', headers: headers

      ids = json[:captured_terms].map { |ct| ct[:id] }
      expect(ids).to eq([basica.id, rara.id, sin_banda.id])
    end

    it 'incluye el veredicto calculado con el nivel del usuario y las veces que se capturó' do
      language_role.update!(fluency_level: 3)
      term = language_role.captured_terms.create!(term: 'aprovechar', state: :on_list, frequency_level: 5)
      2.times { term.ai_responses.create!(question: nil, response_json: {}) } # dos capturas
      term.ai_responses.create!(question: '¿y en pasado?', response_json: {}) # un follow-up no cuenta

      get '/api/v1/captured_terms', headers: headers

      json_term = json[:captured_terms].first
      expect(json_term[:times_seen]).to eq(2)
      expect(json_term[:recommendation][:verdict]).to eq('deck_now') # banda 5 - 1 por repetición = siguiente nivel de 3
      expect(json_term[:recommendation][:kind]).to eq('next_level')
    end

    it 'expone short_gloss para que la lista pinte las dos piezas por separado' do
      term = language_role.captured_terms.create!(term: 'llevar', state: :on_list)
      term.ai_responses.create!(
        question: nil,
        response_json: { 'short_gloss' => { 'disambiguator' => 'transportar a otro lugar',
                                            'translation' => 'carry, take' } }
      )

      get '/api/v1/captured_terms', headers: headers

      gloss = json[:captured_terms].first[:short_gloss]
      expect(gloss[:disambiguator]).to eq('transportar a otro lugar')
      expect(gloss[:translation]).to eq('carry, take')
    end
  end

  describe 'GET /api/v1/captured_terms/:id' do
    it 'devuelve la entrada con sus ai_responses en orden' do
      term = language_role.captured_terms.create!(term: 'llevar')
      term.ai_responses.create!(question: nil, response_json: { 'a' => 1 })
      term.ai_responses.create!(question: '¿y esto?', response_json: { 'b' => 2 })

      get "/api/v1/captured_terms/#{term.id}", headers: headers

      expect(json[:captured_term][:term]).to eq('llevar')
      expect(json[:ai_responses].size).to eq(2)
      expect(json[:ai_responses].first[:question]).to eq(nil)
      expect(json[:ai_responses].last[:question]).to eq('¿y esto?')
    end
  end
end
