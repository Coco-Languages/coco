require "rails_helper"

RSpec.describe CardHints do
  let(:es) { create(:language, :español) }
  let(:user) { create(:user) }
  let(:llevar) { Lemma.for!(es, "llevar") }

  before do
    %w[llevó llevaba lleva llevo].each { |form| Inflection.create!(language: es, lemma: llevar, form: form, source: "list") }
  end

  def answer(lemma: "llevar", disambiguator: "transportar algo", meaning: "Mover algo de un lugar a otro.",
             translation: "carry, take", examples: [ "Siempre lleva paraguas.", "Llévatelo a casa." ])
    { "detected_case" => "target_language", "lemma" => lemma,
      "short_gloss" => { "disambiguator" => disambiguator, "translation" => translation },
      "meaning" => { "target_language_version" => {
        "primary_meaning" => meaning,
        "example_sentences" => examples.map { |sentence| { "sentence" => sentence, "translation" => "t" } } } } }
  end

  def card_for(type, data: answer, term: "llevar", context: "Mi hermano me llevó al aeropuerto.", sense: nil, **attrs)
    entry = CapturedTerm.create!(user: user, language: es, term: term, context: context, sense: sense, state: :learned)
    search = entry.ai_responses.create!(question: nil, response_json: data, meta: {})
    Flashcard.create!(user: user, language: es, captured_term: entry, ai_response: search, card_type: type,
                      front: attrs[:front] || data.dig("short_gloss", "disambiguator"), back: attrs[:back] || term)
  end

  def kinds(card) = described_class.for(card).map { |hint| hint["kind"] }
  def texts(card) = described_class.for(card).map { |hint| hint["text"] }

  it "Definición: la palabra en tu idioma y oraciones tapadas, sin repetir el significado aunque hayas editado el frente" do
    [ "Mover algo de un lugar a otro.", "Mover algo de un lugar a otro (con las manos)." ].each do |front|
      expect(kinds(card_for(:definition, front: front))).to eq(%w[translation sentence sentence])
    end
  end

  it "una Definición vieja, con la seña al frente, todavía da el significado completo primero" do
    card = card_for(:definition)
    expect(kinds(card)).to eq(%w[meaning translation sentence sentence])
    expect(texts(card)).to eq([ "Mover algo de un lugar a otro.", "carry, take", "Siempre ___ paraguas.", "___ a casa." ])
  end

  it "Traducción: seña corta, significado completo, oraciones; nunca lo que ya está en el frente" do
    card = card_for(:term_translation, front: "carry, take")
    expect(kinds(card)).to eq(%w[short meaning sentence sentence])
    expect(card_for(:term_translation, front: "transportar algo").then { kinds(_1) }).to eq(%w[meaning sentence sentence])
  end

  it "Oración entera (lemma null): sin la nota de la IA como seña" do
    data = answer(lemma: nil, disambiguator: "a full sentence, not a dictionary entry", translation: "No vine preparado.",
                  meaning: "Said when you weren't ready.", examples: [])
    card = card_for(:phrase_translation, data: data, term: "I didn’t come prepared", front: "No vine preparado.")
    expect(kinds(card)).to eq([])
  end

  it "Frase: la palabra, su seña y oraciones, sin la del dorso ni tu propia oración" do
    card = card_for(:phrase_translation, front: "Always carries an umbrella.", back: "Siempre lleva paraguas.",
                                         data: answer(examples: [ "Siempre lleva paraguas.", "Mi hermano me llevó al aeropuerto.", "Lo llevaba en la mano." ]))
    expect(texts(card)).to eq([ "carry, take", "transportar algo", "Lo ___ en la mano." ])
  end

  it "en la definición tapa el lema y las formas no ambiguas, no las que son otra palabra" do
    parar = Lemma.for!(es, "parar")
    %w[paró para].each { |form| Inflection.create!(language: es, lemma: parar, form: form, source: "list") }
    Lemma.for!(es, "para") # la preposición
    card = card_for(:definition, term: "parar",
                                 data: answer(lemma: "parar", meaning: "Parar: que algo deje de moverse, como cuando paró el tren para siempre.",
                                              examples: [ "El autobús para aquí." ]))
    expect(texts(card).first).to eq("___: que algo deje de moverse, como cuando ___ el tren para siempre.")
    # en la oración (de esta acepción) se tapan todas
    expect(texts(card).last).to eq("El autobús ___ aquí.")
  end

  it "salta la oración donde no encuentra la palabra (nunca la muestra sin tapar)" do
    card = card_for(:definition, data: answer(examples: [ "Me trajo flores.", "¿Lo llevo yo?" ]))
    expect(texts(card).last(1)).to eq([ "¿Lo ___ yo?" ])
    expect(kinds(card).count("sentence")).to eq(1)
  end

  it "mayúsculas da igual, acentos no: 'Lleva' sí, 'llevó' solo si es forma" do
    card = card_for(:definition, data: answer(examples: [ "LLEVA el abrigo.", "Él llevó todo." ]))
    expect(texts(card).last(2)).to eq([ "___ el abrigo.", "Él ___ todo." ])
  end

  it "una locución se tapa entera, nunca sus palabras sueltas, y con su primera palabra flexionada" do
    darse = Lemma.for!(es, "dar")
    %w[di dio].each { |form| Inflection.create!(language: es, lemma: darse, form: form, source: "list") }
    card = card_for(:definition, term: "darse cuenta",
                                 data: answer(lemma: "darse cuenta", meaning: "Notar algo de pronto.",
                                              examples: [ "Me di cuenta tarde.", "No se dio cuenta de nada.", "La cuenta, por favor." ]))
    expect(texts(card).last(2)).to eq([ "Me ___ ___ tarde.", "No se ___ ___ de nada." ])
  end

  it "un pronominal toma las formas del verbo, y una locución puede venir partida por hasta dos palabras" do
    poner = Lemma.for!(es, "poner")
    %w[pongo pone pongas].each { |form| Inflection.create!(language: es, lemma: poner, form: form, source: "list") }
    ponerse = card_for(:definition, term: "ponerse",
                                    data: answer(lemma: "ponerse", examples: [ "Me pongo triste.", "No te pongas nervioso." ]))
    expect(texts(ponerse).last(2)).to eq([ "Me ___ triste.", "No te ___ nervioso." ])

    dar = Lemma.for!(es, "dar")
    %w[dio da].each { |form| Inflection.create!(language: es, lemma: dar, form: form, source: "list") }
    risa = card_for(:definition, term: "dar risa",
                                 data: answer(lemma: "dar risa", examples: [ "Esa película me dio mucha risa.", "¿Qué te da tanta risa?",
                                                                             "Me dio igual, pero luego entró la risa." ]))
    expect(texts(risa).last(2)).to eq([ "Esa película me ___ mucha ___.", "¿Qué te ___ tanta ___?" ])
    expect(kinds(risa).count("sentence")).to eq(2)
  end

  it "no parte en verbo + pronombre una palabra que ya es forma de otra cosa (vale, vela)" do
    ir = Lemma.for!(es, "ir")
    %w[va ve voy].each { |form| Inflection.create!(language: es, lemma: ir, form: form, source: "list") }
    Inflection.create!(language: es, lemma: Lemma.for!(es, "valer"), form: "vale", source: "list")
    Lemma.for!(es, "vela")
    card = card_for(:definition, term: "ir", data: answer(lemma: "ir", examples: [ "Vale, mañana voy.", "Enciende la vela y ve.", "Vete ya." ]))
    expect(texts(card).last(3)).to eq([ "Vale, mañana ___.", "Enciende la vela y ___.", "___ ya." ])
  end

  it "una palabra con apóstrofo o guion cuenta entera, con ’ o ', y el texto en NFD también" do
    fr = create(:language, :francés)
    card = lambda do |lemma, meaning, examples|
      entry = CapturedTerm.create!(user: user, language: fr, term: lemma, state: :learned)
      search = entry.ai_responses.create!(question: nil, meta: {}, response_json: answer(lemma: lemma, meaning: meaning, examples: examples))
      Flashcard.create!(user: user, language: fr, captured_term: entry, ai_response: search, card_type: :definition, front: "f", back: lemma)
    end
    today = card.("aujourd'hui", "Aujourd'hui veut dire ce jour.", [ "Il fait beau aujourd’hui.", "Aujourd'hui-même ? Non." ])
    expect(described_class.definition_front(today)).to eq("___ veut dire ce jour.")
    expect(texts(today)).to eq([ "carry, take", "Il fait beau ___." ])
    # "l'eau": si la palabra entera no es forma, cuenta cada parte
    water = card.("eau", "Liquide.", [ "Je bois de l'eau.", "L’eau est froide." ])
    expect(texts(water).last(2)).to eq([ "Je bois de l'___.", "L’___ est froide." ])

    nfd = card_for(:definition, data: answer(examples: [ "Él lo llevó.".unicode_normalize(:nfd) ]))
    expect(texts(nfd).last).to eq("Él lo ___.")
  end

  it "suma las oraciones reales de otros (de páginas públicas), nunca las tuyas" do
    sense = create(:sense, text: "llevar", language: es)
    other = create(:user)
    sense.sense_examples.create!(user: other, sentence: "Llevaba la mochila.", context_url: "https://elpais.com")
    sense.sense_examples.create!(user: other, sentence: "Lleva un mensaje privado.", context_url: nil)
    sense.sense_examples.create!(user: user, sentence: "Lleva mi oración.", context_url: "https://elpais.com")
    card = card_for(:definition, sense: sense, data: answer(examples: []))
    expect(texts(card).last(1)).to eq([ "___ la mochila." ])
  end

  it "una carta de '¿cómo digo?' o sin entrada no tiene pistas" do
    native = card_for(:term_translation, data: { "detected_case" => "native_language" }, front: "to carry")
    loose = Flashcard.create!(user: user, language: es, card_type: :definition, front: "f", back: "b")
    expect(described_class.for(native)).to eq([])
    expect(described_class.for(loose)).to eq([])
  end

  it "'¿cómo digo?' con tu oración: la nota de uso (con la opción tapada) y la traducción de la opción; sin oraciones" do
    data = { "detected_case" => "native_language", "translation_options" => [
      { "target_phrase" => "de un día para otro", "native_translation" => "overnight", "usage_note_native_lang" => "Means suddenly." },
      { "target_phrase" => "cualquier día de estos", "native_translation" => "any of these days",
        "usage_note_native_lang" => "Colloquial; Cualquier día de estos is the closest." }
    ] }
    entry = CapturedTerm.create!(user: user, language: es, term: "any day now", context: "It should arrive any day now.", state: :learned)
    search = entry.ai_responses.create!(question: nil, response_json: data, meta: {})
    card = Flashcard.create!(user: user, language: es, captured_term: entry, ai_response: search, card_type: :phrase_translation,
                             front: "It should arrive any day now.", back: "Debería llegar cualquier día de estos.",
                             extra: { "hint" => "Colloquial; Cualquier día de estos is the closest.", "option" => "cualquier día de estos" })
    expect(described_class.for(card)).to eq([ { "kind" => "usage", "text" => "Colloquial; ___ ___ ___ ___ is the closest." },
                                              { "kind" => "translation", "text" => "any of these days" } ])
    expect(described_class.grade(card, "easy", 1)).to eq([ "good", 1 ]) # con pista, sin Fácil

    # una carta vieja de una opción (dorso = la opción): solo la nota, que antes iba a la vista
    old = Flashcard.create!(user: user, language: es, captured_term: entry, ai_response: search, card_type: :term_translation,
                            front: "overnight", back: "de un día para otro", extra: { "hint" => "Means suddenly." })
    expect(texts(old)).to eq([ "Means suddenly." ])

    # "Solo la frase" desde 2026-11-30: frente = lo que buscaste; la traducción de la opción es pista
    phrase = Flashcard.create!(user: user, language: es, captured_term: entry, ai_response: search, card_type: :term_translation,
                               front: "any day now", back: "de un día para otro", extra: { "option" => "de un día para otro" })
    expect(texts(phrase)).to eq([ "Means suddenly.", "overnight" ])
  end

  it "'¿cómo digo?': con dos búsquedas de la misma frase, la opción de la suya" do
    entry = CapturedTerm.create!(user: user, language: es, term: "esperar con ansias", context: "Espero con ansias esa semana", state: :learned)
    entry.ai_responses.create!(question: nil, meta: {}, response_json: { "detected_case" => "native_language", "translation_options" => [
      { "target_phrase" => "I'm really looking forward to", "native_translation" => "tengo muchas ganas de" } ] })
    second = entry.ai_responses.create!(question: nil, meta: {}, created_at: 1.second.from_now, response_json: { "detected_case" => "native_language", "translation_options" => [
      { "target_phrase" => "I can't wait for", "native_translation" => "no puedo esperar a que llegue", "usage_note_native_lang" => "Informal." } ] })
    card = Flashcard.create!(user: user, language: es, captured_term: entry, ai_response: second, card_type: :phrase_translation,
                             front: "Espero con ansias esa semana", back: "I can't wait for that week.",
                             extra: { "hint" => "Informal.", "option" => "I can't wait for" })
    expect(texts(card)).to eq([ "Informal.", "no puedo esperar a que llegue" ])

    # no se sabe de cuál salió (una de antes del 26/12/2026): lo suyo, nada de ninguna de las dos
    card.update!(ai_response: nil)
    expect(texts(card)).to eq([ "Informal." ])
  end

  describe ".grade" do
    let(:card) { card_for(:definition) }

    it "sin pista, las 4; con pista de significado, sin Fácil; con oración, solo Mal o Regular" do
      expect(described_class.grade(card, "easy", 0)).to eq([ "easy", 0 ])
      expect(described_class.grade(card, "easy", 1)).to eq([ "good", 1 ])
      expect(described_class.grade(card, "good", 2)).to eq([ "good", 2 ])
      expect(described_class.grade(card, "good", 3)).to eq([ "hard", 3 ])
      expect(described_class.grade(card, "wrong", 3)).to eq([ "wrong", 3 ])
      expect(described_class.grade(card, "easy", 99)).to eq([ "hard", 4 ])
    end
  end
end
