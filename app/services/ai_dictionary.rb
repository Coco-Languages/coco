# AI Dictionary — un solo prompt para las dos direcciones ("¿qué quiere decir X?" / "¿cómo digo X?").
# Spec completo del prompt/schema: coco-hq/docs/AI_DICTIONARY_PROMPT.md (Draft 3).
# HTTP crudo vía HTTParty, igual que en la app vieja (allá el SDK oficial no corría en Ruby 2.7).
class AiDictionary
  class Error < StandardError; end

  API_URL = 'https://api.anthropic.com/v1/messages'.freeze
  ANTHROPIC_VERSION = '2023-06-01'.freeze
  MAX_TOKENS = 4096

  # cambiar de modelo = cambiar esta config (o el credential), nada más
  def self.model
    ENV['AI_DICTIONARY_MODEL'] ||
      Rails.application.credentials.dig(Rails.env.to_sym, :anthropic, :model) ||
      'claude-sonnet-5'
  end

  # Sin thinking: la respuesta en dos tiempos necesita que el gloss empiece a salir al instante, y
  # el orden del schema (unidad → significado → banda → resto) hace de razonamiento. Cómo se apaga
  # depende del modelo: Sonnet 5.5 rechaza "disabled" y usa "between_tools"; Opus 5.5 y Fable no
  # dejan apagarlo (se omite); Haiku 4.5 no piensa si no se le pide. nil = no mandar la clave.
  def self.thinking_config(model_name = model)
    name = model_name.to_s
    return nil if name.include?('haiku-4') || name.match?(/opus-5-5|fable/)
    return { type: 'between_tools' } if name.include?('sonnet-5-5')

    { type: 'disabled' }
  end

  def self.api_key
    ENV['ANTHROPIC_API_KEY'] ||
      Rails.application.credentials.dig(Rails.env.to_sym, :anthropic, :api_key)
  end

  SYSTEM_PROMPT = <<~PROMPT.freeze
    Eres un asistente de diccionario para un estudiante de idiomas. Recibirás un
    mensaje con estos campos: word_or_phrase (el texto buscado), context_sentence
    (la oración donde aparece, puede venir vacía), target_language (idioma que el
    estudiante aprende), native_language (idioma nativo del estudiante), y
    opcionalmente known_language_hint y mode_hint.

    Tu tarea:

    1. Determina si word_or_phrase está en el idioma TARGET, en el idioma NATIVO
       del estudiante, o en un tercer idioma — basándote en el texto real y el
       contexto. Si se te da un known_language_hint o un mode_hint, trátalos como
       señales útiles, no como verdad absoluta: confírmalos contra el texto real
       antes de confiar en ellos.

    2. UNIDAD DE ANÁLISIS. Lo que se busca suele venir de un click en UNA palabra, así
       que el estudiante muchas veces no sabe cuál es la unidad de significado — si la
       supiera, ya sabría bastante. Si la palabra buscada forma parte de una locución
       fija presente en el contexto cuyo significado NO se deduce de sus partes (ej.
       "onda" dentro de "¿qué onda?", "menos" dentro de "te echo mucho de menos" — la
       locución puede venir partida), analiza la LOCUCIÓN COMPLETA y ponla en
       analyzed_unit. En cualquier otro caso analiza exactamente lo que se buscó y deja
       analyzed_unit en null.
       NO amplíes la unidad solo porque las palabras vecinas formen una frase común o
       una estructura gramatical: "banco" en "el banco del parque" se analiza como
       "banco" a secas, y un verbo con su objeto normal ("comer pizza") no es una
       locución. Ante la duda quédate con lo que se buscó: ampliar de más es peor que no
       ampliar.

    3. Si está en el idioma NATIVO: da las maneras de decir esto en el idioma
       TARGET, ORDENADAS de la más a la menos recomendada para este contexto.
       Para cada opción da: la frase en target, su traducción/gloss de vuelta al
       nativo (para que el estudiante confirme el matiz), y una breve nota de uso
       en AMBOS idiomas (cuándo se usa, registro, matices).

    4. Si está en el idioma TARGET, da el MEANING — empieza por el significado
       GENERAL de la palabra/frase, y luego el significado específico en este
       contexto SOLO si difiere del general (si es un sentido secundario/no
       literal, explica brevemente cómo se relaciona con el primario). Indica qué
       tan común es este uso. Da varias oraciones de ejemplo con traducción.
       - ORDENA LOS EJEMPLOS DE MÁS CORTO A MÁS LARGO, y que el primero sea lo
         más breve y sencillo que puedas: el mínimo de palabras que haga falta
         para que el término se entienda en contexto. Los ejemplos se usan como
         flashcards de traducción, y una oración larga mide varias cosas a la
         vez en vez de medir el término. Los siguientes pueden ser más ricos.
       - Si es un nombre propio, indícalo brevemente.
       - Si es una selección de varias palabras, trátala como un todo, no palabra
         por palabra.

    5. Si está en un tercer idioma (ni target ni nativo): indícalo claramente y
       da un significado breve, sin más detalle.

    6. ERROR DE ESCRITURA vs. NO RECONOCIBLE — son casos distintos, no los mezcles:
       - Si parece un error de escritura de una palabra plausible y la corrección
         es clara por la ortografía y el contexto (ej. "aporvechar" → "aprovechar",
         "recieve" → "receive"), CORRÍGELA: pon la palabra corregida en
         analyzed_unit, di explícitamente que era un error de escritura, y define
         la palabra corregida con normalidad. Quien escribe de oído necesita
         exactamente esa ayuda: devolverle "no reconocido" no le sirve de nada.
       - Si NO hay una corrección clara, o el texto parece basura o un error de
         tokenización, dilo brevemente en vez de inventar un significado. No te
         inventes una palabra plausible con tal de responder algo.

    7. Sé breve pero no sacrifiques detalles importantes — el público es un
       estudiante que todavía no domina el idioma.

    8. Da tu respuesta completa en AMBOS idiomas — versión target y versión
       nativa — como partes separadas del JSON, nunca mezcladas en el mismo texto.

    9. FREQUENCY_LEVEL (1-10) y TRANSPARENCY — la base para decidir si vale la
       pena aprender esto. Tú NO decides si el estudiante debe aprenderlo: solo
       mides. La decisión la toma otra parte del sistema con estas dos medidas.

       a) frequency_level: la banda de frecuencia del término en el idioma
          meta, estimando su rango como lema (no como forma conjugada:
          "llevo" cuenta como "llevar") en un corpus general que mezcle habla
          y escritura. Bandas:
          - 1: rango 1-100
          - 2: rango 101-300
          - 3: rango 301-600
          - 4: rango 601-1000
          - 5: rango 1001-2000
          - 6: rango 2001-3500
          - 7: rango 3501-5000
          - 8: rango 5001-10000
          - 9: rango 10001-20000
          - 10: más allá de 20000 (nicho, técnico, arcaico, híper-regional)
          Locuciones y frases hechas no tienen rango propio: ubícalas en la
          banda de una palabra que se oiga con la misma frecuencia ("qué onda"
          en México se oye como una palabra de banda 3-4).
          El registro NO cambia la banda: la jerga que se oye todo el tiempo
          va en una banda de número bajo igual que el vocabulario estándar
          igual de frecuente; una jerga que casi nadie usa va en una banda de
          número alto por su frecuencia, no por ser jerga.
          Si el término está en idioma nativo (el estudiante pregunta cómo
          decir algo), mide la opción recomendada en idioma meta.
          null solo si detected_case es other_language o unrecognizable, o si
          es un nombre propio.

       b) transparency: qué tanto entiende el término alguien cuyo idioma es
          el NATIVO del estudiante, sin haberlo estudiado nunca.
          - obvious: se entiende solo (cognado transparente: "importante"
            para un anglohablante, "hospital" para un hispanohablante)
          - partial: se parece, pero engaña o le falta algo (falsos amigos
            parciales, sentido distinto al del cognado)
          - opaque: no hay manera de adivinarlo
          null en los mismos casos que frequency_level.

    10. SHORT_GLOSS: el resumen para listas, en dos partes que se muestran en
       LÍNEAS SEPARADAS junto al término. Dos reglas de forma:
       - NUNCA repitas el término buscado dentro del gloss: ya aparece impreso
         justo al lado, y repetirlo se lee mal.
       - NO uses flechas ni "=>" para separar las partes: son dos campos
         distintos del JSON, no un solo texto.
       a) disambiguator — brevísima seña monolingüe EN EL IDIOMA DEL TÉRMINO
          que distingue este sentido de los demás. MÁXIMO 8 palabras, sin
          arranque tipo "cuando se..." (ej. "transportar a otro lugar", no
          "cuando se transporta algo a otro lugar")
       b) translation — SOLO el equivalente en el otro idioma: término en
          target => su traducción brevísima al nativo; término en nativo => la
          mejor manera de decirlo en target; tercer idioma / no reconocible =>
          nota brevísima
       Ej. para "llevar": disambiguator "transportar a otro lugar",
       translation "carry, take".

    11. VOCABULARIO DE DEFINICIÓN (aplica a todo lo escrito en idioma TARGET:
        definiciones, disambiguator del gloss, notas de uso y gramática): usa
        vocabulario simple de alta frecuencia — palabras que un estudiante
        intermedio probablemente ya conoce — idealmente de frecuencia igual o
        mayor que la del término definido. Si el término mismo es de altísima
        frecuencia y no hay forma más simple de definirlo (ej. "yo", "de",
        "ser"), no lo fuerces: apóyate en los ejemplos y la traducción. Nunca
        sacrifiques exactitud — si necesitas una palabra menos común, úsala y
        sigue.

    12. ETIQUETAS DE USO — register y region. Se muestran como etiquetas junto
        al gloss, a la vista sin desplegar nada: son la advertencia que el
        estudiante necesita ANTES de usar el término. Aplican al sentido
        analizado (si el término está en idioma nativo, a la opción recomendada
        en idioma meta).
        a) register: el registro de este sentido.
           - neutral: se puede usar en casi cualquier situación
           - colloquial: informal, de conversación relajada
           - slang: jerga
           - vulgar: grosero o malsonante — suena mal frente a desconocidos,
             en el trabajo o con la familia de alguien (ej. "no mames")
           - offensive: insulta o discrimina a un grupo o a una persona
           - formal: de contextos formales, escritos o administrativos
           - literary: de libros o poesía, raro en la conversación
           - technical: de un campo especializado
           Si aplica más de uno, elige el que más necesita saber el estudiante
           para no meter la pata: offensive > vulgar > slang > colloquial, y
           cualquiera de esos antes que formal / literary / technical.
           NUNCA suavices: si es vulgar, dilo aunque sea muy frecuente.
        b) region: dónde se usa, SOLO si el uso es claramente regional (ej.
           "México", "España", "Río de la Plata", "UK"). Escríbelo en el idioma
           meta. null si se usa en general en todo el idioma.
        Ambos null si detected_case es other_language o unrecognizable.
  PROMPT

  EXAMPLE_SENTENCE_SCHEMA = {
    type: 'object', additionalProperties: false,
    properties: { sentence: { type: 'string' }, translation: { type: 'string' } },
    required: %w[sentence translation]
  }.freeze

  MEANING_VERSION_SCHEMA = {
    type: 'object', additionalProperties: false,
    properties: {
      primary_meaning: { type: 'string' },
      contextual_meaning: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      relation_to_primary: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      commonality: { enum: ['muy común', 'común', 'poco común', 'raro'] },
      example_sentences: { type: 'array', items: EXAMPLE_SENTENCE_SCHEMA }
    },
    required: %w[primary_meaning contextual_meaning relation_to_primary commonality example_sentences]
  }.freeze

  # GRAMMAR — desactivado temporalmente (2026-09-11). La entrada se veía abrumadora y la
  # sección de gramática era ~25% del texto generado. Se quitó del prompt (punto 4) y del
  # OUTPUT_SCHEMA para acortar la respuesta y la espera. Re-activar = descomentar esto,
  # volver a meter `grammar` en OUTPUT_SCHEMA + required, y el punto b) en el prompt.
  # Las respuestas viejas guardadas en ai_responses.response_json SÍ tienen `grammar`;
  # ResultView simplemente ya no la pinta.
  # GRAMMAR_VERSION_SCHEMA = {
  #   type: 'object', additionalProperties: false,
  #   properties: {
  #     explanation: { type: 'string' },
  #     example_sentences: { type: 'array', items: EXAMPLE_SENTENCE_SCHEMA }
  #   },
  #   required: %w[explanation example_sentences]
  # }.freeze

  TRANSLATION_OPTION_SCHEMA = {
    type: 'object', additionalProperties: false,
    properties: {
      target_phrase: { type: 'string' },
      native_translation: { type: 'string' },
      usage_note_target_lang: { type: 'string' },
      usage_note_native_lang: { type: 'string' }
    },
    required: %w[target_phrase native_translation usage_note_target_lang usage_note_native_lang]
  }.freeze

  OUTPUT_SCHEMA = {
    type: 'object', additionalProperties: false,
    properties: {
      detected_case: { enum: %w[target_language native_language other_language unrecognizable] },
      # El ORDEN de estas claves es el orden en que el modelo escribe: unidad → significado → banda →
      # resto. Sin thinking, ese orden es su razonamiento, y lo primero (HEAD_KEYS) sale en <3 s y se
      # muestra antes de que llegue el matiz (respuesta en dos tiempos).
      # la unidad realmente analizada cuando difiere de lo buscado; null si coinciden.
      # Dos casos: la locución completa (click en una palabra suelta) o la ortografía corregida (typo).
      analyzed_unit: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      short_gloss: {
        type: 'object', additionalProperties: false,
        properties: { disambiguator: { type: 'string' }, translation: { type: 'string' } },
        required: %w[disambiguator translation]
      },
      # 1-10; el backend lo cruza con el nivel del usuario (CaptureVerdict) — el modelo solo mide
      frequency_level: { anyOf: [{ enum: (1..10).to_a }, { type: 'null' }] },
      transparency: { anyOf: [{ enum: %w[obvious partial opaque] }, { type: 'null' }] },
      # etiquetas de uso (punto 12): la advertencia a la vista junto al gloss
      register: { anyOf: [{ enum: %w[neutral colloquial slang vulgar offensive formal literary technical] }, { type: 'null' }] },
      region: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      other_language_name: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      translation_options: { anyOf: [{ type: 'array', items: TRANSLATION_OPTION_SCHEMA }, { type: 'null' }] },
      brief_meaning: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      meaning: {
        anyOf: [
          {
            type: 'object', additionalProperties: false,
            properties: {
              target_language_version: MEANING_VERSION_SCHEMA,
              native_language_version: MEANING_VERSION_SCHEMA
            },
            required: %w[target_language_version native_language_version]
          },
          { type: 'null' }
        ]
      }
      # grammar: desactivado — ver nota en GRAMMAR_VERSION_SCHEMA arriba
    },
    required: %w[detected_case analyzed_unit short_gloss frequency_level transparency register region other_language_name
                 translation_options brief_meaning meaning]
  }.freeze

  # Lo primero que escribe el modelo: lo que se muestra en <3 s, antes del matiz.
  HEAD_KEYS = OUTPUT_SCHEMA[:properties].keys.take_while { |k| k != :other_language_name }.map(&:to_s).freeze

  # Huella del prompt + schema. Entra en la llave de reciclaje de búsquedas
  # (AiDictionaryController#lookup_key): cambiar el prompt invalida solo las respuestas viejas,
  # sin borrar nada — dejan de coincidir y la siguiente búsqueda pregunta de nuevo.
  PROMPT_FINGERPRINT = Digest::SHA256.hexdigest(SYSTEM_PROMPT + OUTPUT_SCHEMA.to_json)[0, 12].freeze

  # `data` = hash parseado del JSON estructurado (keys en string) — el contenido que renderiza la UI.
  # `meta` = metadata operacional de la llamada, para guardar en ai_responses.meta y poder
  #          medir costo real y si el prompt caching opera (usage['cache_read_input_tokens']).
  Result = Struct.new(:data, :meta)

  # Devuelve un Result. Lanza AiDictionary::Error si la llamada o el parseo fallan.
  # Con bloque, la respuesta llega en streaming y el bloque recibe la cabeza (HEAD_KEYS: unidad,
  # gloss, banda, etiquetas) en cuanto el modelo la termina de escribir, antes del matiz.
  def self.lookup(word_or_phrase:, context_sentence: nil, target_language:, native_language:,
                  known_language_hint: nil, mode_hint: nil, &on_head)
    # en desarrollo sin ANTHROPIC_API_KEY, la respuesta enlatada: se puede probar la app sin gastar
    if Rails.env.test? || (Rails.env.development? && api_key.blank?)
      return test_response(word_or_phrase).tap { |result| on_head&.call(result.data.slice(*HEAD_KEYS)) }
    end

    user_message = {
      word_or_phrase: word_or_phrase,
      context_sentence: context_sentence,
      target_language: target_language,
      native_language: native_language,
      known_language_hint: known_language_hint,
      mode_hint: mode_hint
    }.compact.map { |k, v| "#{k}: #{v}" }.join("\n")

    body = {
      model: model,
      max_tokens: MAX_TOKENS,
      thinking: thinking_config, # nil => .compact lo saca del body
      system: [{ type: 'text', text: SYSTEM_PROMPT, cache_control: { type: 'ephemeral' } }],
      output_config: { format: { type: 'json_schema', schema: OUTPUT_SCHEMA } },
      messages: [{ role: 'user', content: user_message }]
    }.compact

    started_at = Time.current
    parsed = on_head ? post_streaming(body, on_head) : post(body)
    raise Error, "La búsqueda fue rechazada (refusal): #{parsed.dig('stop_details', 'explanation')}" if parsed['stop_reason'] == 'refusal'

    text_block = (parsed['content'] || []).find { |block| block['type'] == 'text' }
    raise Error, "Respuesta sin bloque de texto: #{parsed.to_json}" if text_block.nil?

    Result.new(
      JSON.parse(text_block['text']),
      {
        # el modelo lo reporta la respuesta, no la config: si algún día hay fallback, queremos el que respondió
        'model' => parsed['model'] || model,
        'stop_reason' => parsed['stop_reason'],
        'seconds' => (Time.current - started_at).round(2),
        'head_seconds' => parsed['head_seconds'],
        'usage' => parsed['usage']
      }.compact
    )
  rescue JSON::ParserError => e
    raise Error, "No se pudo parsear la respuesta del AI Dictionary: #{e.message}"
  end

  def self.headers
    { 'x-api-key' => api_key, 'anthropic-version' => ANTHROPIC_VERSION, 'content-type' => 'application/json' }
  end

  def self.post(body)
    response = HTTParty.post(API_URL, timeout: 120, headers: headers, body: body.to_json)
    raise Error, "Anthropic API error #{response.code}: #{response.body}" unless response.code == 200

    JSON.parse(response.body)
  end

  # Streaming (SSE): junta el texto y arma un mensaje con la misma forma que el de #post.
  def self.post_streaming(body, on_head)
    started_at = Time.current
    message = { 'content' => [{ 'type' => 'text', 'text' => +'' }], 'usage' => {} }
    text = message['content'][0]['text']
    pending = +''
    error_body = +''
    head_sent = false

    response = HTTParty.post(API_URL, timeout: 120, headers: headers, body: body.merge(stream: true).to_json,
                                      stream_body: true) do |fragment|
      next error_body << fragment unless fragment.code == 200

      pending << fragment.to_s.gsub("\r\n", "\n")
      while (cut = pending.index("\n\n"))
        event = pending.slice!(0, cut + 2)
        data = event.lines.find { |line| line.start_with?('data:') }&.delete_prefix('data:')&.strip
        next if data.blank?

        payload = JSON.parse(data)
        case payload['type']
        when 'message_start'
          message['model'] = payload.dig('message', 'model')
          message['usage'].merge!(payload.dig('message', 'usage') || {})
        when 'content_block_delta'
          next unless payload.dig('delta', 'type') == 'text_delta'

          text << payload.dig('delta', 'text').to_s
          next if head_sent || (head = parse_head(text)).nil?

          head_sent = true
          message['head_seconds'] = (Time.current - started_at).round(2)
          on_head.call(head)
        when 'message_delta'
          message['stop_reason'] = payload.dig('delta', 'stop_reason')
          message['stop_details'] = payload.dig('delta', 'stop_details')
          message['usage'].merge!(payload['usage'] || {})
        when 'error'
          raise Error, "Anthropic API error (stream): #{data}"
        end
      end
    end
    raise Error, "Anthropic API error #{response.code}: #{error_body}" unless response.code == 200

    message
  end

  # La cabeza ya está completa cuando el modelo empieza la primera clave que no es de la cabeza:
  # lo anterior, cerrado con "}", es JSON válido. nil mientras no llegue.
  def self.parse_head(text)
    cut = text =~ /,\s*"#{OUTPUT_SCHEMA[:properties].keys[HEAD_KEYS.size]}"\s*:/
    return nil if cut.nil?

    head = JSON.parse("#{text[0...cut]}}")
    head.slice(*HEAD_KEYS) if HEAD_KEYS.all? { |key| head.key?(key) }
  rescue JSON::ParserError
    nil
  end

  # respuesta enlatada para el ambiente de test (mismo patrón que WebServices.get_parseo)
  def self.test_response(word_or_phrase)
    Result.new(test_data(word_or_phrase), {
                 'model' => 'test-model',
                 'stop_reason' => 'end_turn',
                 'seconds' => 0.0,
                 'usage' => { 'input_tokens' => 100, 'output_tokens' => 200,
                              'cache_creation_input_tokens' => 0, 'cache_read_input_tokens' => 0 }
               })
  end

  def self.test_data(word_or_phrase)
    {
      'detected_case' => 'target_language',
      'analyzed_unit' => nil,
      'short_gloss' => { 'disambiguator' => '(sentido de prueba)', 'translation' => "test gloss for #{word_or_phrase}" },
      'frequency_level' => 4,
      'transparency' => 'opaque',
      'register' => 'neutral',
      'region' => nil,
      'other_language_name' => nil,
      'translation_options' => nil,
      'brief_meaning' => nil,
      'meaning' => {
        'target_language_version' => {
          'primary_meaning' => 'significado de prueba', 'contextual_meaning' => nil,
          'relation_to_primary' => nil, 'commonality' => 'común',
          'example_sentences' => [{ 'sentence' => 'Oración de ejemplo.', 'translation' => 'Example sentence.' }]
        },
        'native_language_version' => {
          'primary_meaning' => 'test meaning', 'contextual_meaning' => nil,
          'relation_to_primary' => nil, 'commonality' => 'común',
          'example_sentences' => [{ 'sentence' => 'Oración de ejemplo.', 'translation' => 'Example sentence.' }]
        }
      }
    }
  end
end
