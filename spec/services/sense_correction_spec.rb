require "rails_helper"

RSpec.describe SenseCorrection do
  let!(:user) { create(:user) }
  let!(:user_language) { create(:user_language, :student, user: user) }
  let!(:native) { user.user_languages.create!(native: true, language: create(:language, :inglés)).language }
  let!(:search) { look_up("Quedó impoluto.") }
  let(:term) { search.term }
  let(:sense) { term.sense }

  def look_up(sentence, lang: user_language, native_language: native)
    CaptureSearch.new(user_language: lang, native_language: native_language,
                      params: { word_or_phrase: "impoluto", context_sentence: sentence }).call
  end

  def new_text(sign: "sin ninguna mancha", example: "Oración nueva.", meaning: "Del todo limpio.")
    data = sense.data.deep_dup
    data["short_gloss"]["disambiguator"] = sign
    data["meaning"]["target_language_version"]["primary_meaning"] = meaning
    data["meaning"]["target_language_version"]["example_sentences"] = [ { "sentence" => example } ]
    translation = sense.translations.sole.data.merge("gloss_translation" => "spotless", "primary_meaning" => "Perfectly clean.", "example_translations" => [ "New sentence." ])
    { data: data, translations: { native.id => translation } }
  end

  def correction(**changes)
    described_class.new(sense: sense, lemma: "impoluto", digest: described_class.digest(sense), reason: "mal escrita", **new_text, **changes)
  end

  def card(type)
    candidate = FlashcardCandidates.for(term.reload).find { |c| c[:card_type] == type }
    user_language.flashcards.create!(captured_term: term, **candidate.slice(:card_type, :front, :back))
  end

  def texts(*cards) = cards.map { |c| [ c.reload.front, c.back ] }

  it "publica la acepción, la traducción, el gloss de la lista y las cartas sin editar, con historial" do
    definition, translation = card("definition"), card("term_translation")
    definition.study("good")
    term.update!(note: "mi nota")
    srs = -> { definition.reload.attributes.slice("state", "step", "stability", "difficulty", "next_action_date", "last_action_date") }
    before = described_class.content(sense)

    untouched = -> { [ srs.call, search.response.reload.response_json, term.reload.slice(:context, :note, :state, :listed_at, :form), FlashcardRepetition.count ] }

    expect { correction.publish! }.not_to(change { untouched.call })
    expect(texts(definition, translation)).to eq([ [ "Del todo limpio.", "impoluto" ], [ "spotless", "impoluto" ] ])
    expect(term.reload.translation).to eq("(sin ninguna mancha) spotless")
    expect(search.response.reload.answer.dig("meaning", "native_language_version", "primary_meaning")).to eq("Perfectly clean.")

    revision = SenseRevision.sole
    expect(revision.before).to eq(before)
    expect(revision.after).to eq(described_class.content(sense.reload))
    expect(revision.cards.map { |c| c["id"] }).to contain_exactly(definition.id, translation.id)
    expect { revision.update!(reason: "otro") }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  it "una Definición vieja, con la seña al frente, queda con el significado nuevo; la palabra va tapada" do
    old = card("definition")
    old.update!(front: sense.data.dig("short_gloss", "disambiguator"))
    correction(**new_text(meaning: "Impoluto es del todo limpio.")).publish!
    expect(texts(old)).to eq([ [ "___ es del todo limpio.", "impoluto" ] ])
  end

  it "no toca una carta editada (ninguno de sus lados), ni una de frase cuya oración ya no está" do
    edited, phrase = card("definition"), card("phrase_translation")
    edited.update!(back: "impoluto, impoluta")
    expect { correction.publish! }.not_to(change { texts(edited, phrase) })
    expect(SenseRevision.sole.cards).to be_empty
  end

  it "una carta de frase cuya oración sigue recibe su traducción nueva" do
    phrase = card("phrase_translation")
    correction(**new_text(example: phrase.back)).publish!
    expect(texts(phrase)).to eq([ [ "New sentence.", phrase.back ] ])
  end

  describe "deshacer" do
    it "vuelve todo a como estaba, y queda en el historial" do
      definition = card("definition")
      before = [ described_class.content(sense), texts(definition), term.reload.translation ]
      revision = correction.publish!
      undone = described_class.undo!(revision, reason: "me arrepentí")
      expect([ described_class.content(sense.reload), texts(definition), term.reload.translation ]).to eq(before)
      expect(undone.undoes).to eq(revision)
      expect { described_class.undo!(revision, reason: "otra vez") }.to raise_error(SenseCorrection::Refused, /ya se deshizo/)
    end

    it "nunca pisa lo que alguien editó después de la corrección, ni una carta que ya había editado antes" do
      after, coincidence = card("definition"), card("definition")
      coincidence.update!(front: "Del todo limpio.") # su edición dice, por casualidad, lo mismo que la corrección
      revision = correction.publish!
      after.update!(front: "mi propia seña")
      expect(described_class.plan_undo(revision)["edited"]).to include(after.id)
      expect { described_class.undo!(revision, reason: "x") }.not_to(change { texts(after, coincidence) })
    end

    it "corrige también una carta que se hizo con el texto corregido" do
      old_meaning = sense.data.dig("meaning", "target_language_version", "primary_meaning")
      revision = correction.publish!
      later = travel_to(1.minute.from_now) { card("definition") }
      described_class.undo!(revision, reason: "x")
      expect(texts(later)).to eq([ [ old_meaning, "impoluto" ] ])
    end

    it "también vuelve una carta corregida con la seña al frente que después pasó al significado completo" do
      old_meaning = sense.data.dig("meaning", "target_language_version", "primary_meaning")
      definition = card("definition")
      revision = correction.publish!
      # como quedó una corrección de antes del 27/12/2026: la seña al frente
      sign = sense.reload.data.dig("short_gloss", "disambiguator")
      SenseRevision.where(id: revision.id).update_all(cards: [ { "id" => definition.id, "before" => [ "seña vieja", "impoluto" ], "after" => [ sign, "impoluto" ] } ])
      plan = described_class.plan_undo(revision.reload)
      expect(plan["edited"]).to be_empty
      described_class.undo!(revision, reason: "x")
      expect(texts(definition)).to eq([ [ old_meaning, "impoluto" ] ])
    end

    it "se niega si hay una corrección posterior" do
      first = correction.publish!
      correction(**new_text(sign: "otra seña")).publish!
      expect { described_class.undo!(first, reason: "x") }.to raise_error(SenseCorrection::Refused, /cambió después/)
    end
  end

  it "corrige lo que la IA interpretó de un encuentro, sin tocar el encuentro ni la copia, y se deshace" do
    response = search.response
    copy, meta = response.response_json, response.meta
    fields = { "contextual_meaning" => "nota buena", "contextual_meaning_native" => "good note", "form_translation" => "clean" }
    revision = correction(encounters: { response.id => fields }).publish!
    answer = response.reload.answer
    expect(answer.dig("meaning", "target_language_version", "contextual_meaning")).to eq("nota buena")
    expect(answer.dig("meaning", "native_language_version", "contextual_meaning")).to eq("good note")
    expect([ answer["form_translation"], response.response_json, response.meta ]).to eq([ "clean", copy, meta ])

    # quien busca después la misma oración recibe la nota corregida
    expect(look_up("Quedó impoluto.").data.dig("meaning", "target_language_version", "contextual_meaning")).to eq("nota buena")

    described_class.undo!(revision, reason: "x")
    expect(response.reload.answer["form_translation"]).to eq(copy["form_translation"])
  end

  describe "un encuentro corregido (Michael, revisión de coco#116)" do
    let(:sentence) { "Quedó impoluto." }
    let(:fields) { { "contextual_meaning" => "nota buena", "contextual_meaning_native" => "good note", "form_translation" => "clean" } }

    # solo el encuentro: el texto de la acepción queda igual
    def encounter_only(ids = [ search.response.id ])
      same = { data: sense.data, translations: sense.translations.to_h { |t| [ t.native_language_id, t.data ] } }
      correction(**same, encounters: ids.index_with { fields })
    end

    def learner(email, native_language)
      other = create(:user, email: email)
      other.user_languages.create!(native: true, language: native_language)
      other.user_languages.create!(active: true, native: false, language: user_language.language)
    end

    def notes(response) = AiResponse.encounter_fields(response.reload.answer)

    def share
      answer = DictionaryLookup.new(user: user, language: user_language.language, native_language: native,
                                    params: { word_or_phrase: "impoluto", context_sentence: sentence, mode_hint: "meaning" }).call
      SharedDefinition.snapshot!(user: user, answer: answer, word: "impoluto", context: sentence, language: user_language.language, native_language: native)
    end

    it "compartirlo otra vez da un link nuevo con lo corregido; el ya mandado no cambia" do
      first = share
      expect(share).to eq(first)
      frozen = first.reload.attributes

      revision = encounter_only.publish!
      second = share
      expect(second).not_to eq(first)
      expect(second.response_json.dig("meaning", "target_language_version", "contextual_meaning")).to eq("nota buena")
      expect(first.reload.attributes).to eq(frozen)
      expect(share).to eq(second)

      described_class.undo!(revision, reason: "x")
      expect([ first, second ]).not_to include(share)
      expect(second.reload.response_json.dig("meaning", "target_language_version", "contextual_meaning")).to eq("nota buena")
    end

    it "deshacer la corrección llega a quien recicló el encuentro corregido, y a quien recicló a ese" do
      original = notes(search.response)
      revision = encounter_only.publish!
      copies = %w[a@x.co b@x.co].map { |email| look_up(sentence, lang: learner(email, native)).response }
      expect(copies.map { |copy| copy.meta["recycled_from"] }).to eq([ search.response.id, copies.first.id ])
      expect(copies.map { |copy| notes(copy) }).to all(include(fields))

      expect(described_class.plan_undo(revision)["encounters"].map { |change| change["id"] }).to eq([ search.response, *copies ].map(&:id))
      described_class.undo!(revision, reason: "x")
      expect([ search.response, *copies ].map { |response| notes(response) }).to all(eq(original))
    end

    it "quien lo recicla en otro idioma nativo hereda solo lo del idioma meta" do
      encounter_only.publish!
      copy = look_up(sentence, lang: learner("fr@x.co", french = create(:language, :francés)), native_language: french).response
      expect(notes(copy)["contextual_meaning"]).to eq("nota buena")
      expect(notes(copy).values_at("contextual_meaning_native", "form_translation")).to eq([ nil, nil ])
    end

    it "tu búsqueda repetida dice lo de tu fila, aunque la última de esa oración sea la de otro sin corregir" do
      look_up(sentence, lang: learner("a@x.co", native))
      encounter_only.publish!
      expect(look_up(sentence).data.dig("meaning", "target_language_version", "contextual_meaning")).to eq("nota buena")
    end

    it "la copia que queda en otra entrada tuya también se deshace" do
      original = notes(search.response)
      revision = encounter_only.publish!
      other = user_language.captured_terms.create!(user: user, term: "otra")
      search.response.update!(captured_term: other)
      copy = look_up(sentence).response
      expect(copy).not_to eq(search.response)
      described_class.undo!(revision, reason: "x")
      expect(notes(copy)).to eq(original)
    end

    it "la vista previa enseña cada campo antes y después, y avisa de otras búsquedas con la misma nota" do
      copy = look_up(sentence, lang: learner("a@x.co", native)).response
      before = notes(search.response)
      plan = encounter_only.plan
      expect(plan["encounters"]).to eq([ { "id" => search.response.id, "sentence" => sentence, "fields" => fields.to_h { |field, text| [ field, [ before[field], text ] ] } } ])
      expect(plan["copies"]).to eq([ copy.id ])
      expect(encounter_only([ search.response.id, copy.id ]).plan["copies"]).to be_empty
      expect(search.response.reload.corrections).to be_empty
    end
  end

  describe "se niega, sin escribir nada" do
    def refuses(message, **changes)
      subject = correction(**changes)
      expect { expect { subject.publish! }.to raise_error(SenseCorrection::Refused, message) }
        .not_to(change { [ described_class.content(sense.reload), SenseRevision.count ] })
    end

    it("con otro lema") { refuses(/otro lema/, lemma: "impoluta") }
    it("si la acepción cambió desde que se revisó") { refuses(/cambió desde que se revisó/, digest: "viejo") }
    it("si falta la traducción de un nativo") { refuses(/faltan o sobran traducciones/, translations: {}) }
    it("si un ejemplo no trae traducción") { refuses(/cada ejemplo/, translations: { native.id => new_text[:translations][native.id].merge("example_translations" => []) }) }
    it("con una búsqueda de otra acepción") { refuses(/no son de la acepción/, encounters: { 0 => { "form_translation" => "x" } }) }
    it("con campos que no se conocen") { refuses(/campos que la acepción no tiene/, data: new_text[:data].merge("meanning" => "x")) }
  end
end
