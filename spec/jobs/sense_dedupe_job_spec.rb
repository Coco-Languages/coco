require "rails_helper"

# Fusión de acepciones duplicadas (coco-hq/docs/diccionario-por-acepciones.md › rechazos equivocados).
RSpec.describe SenseDedupeJob, type: :request do
  include ActiveJob::TestHelper

  let(:user_language) { create(:user_language, :student) }
  let!(:user) { user_language.user }
  let(:headers) { valid_headers }

  before { user.user_languages.create!(native: true, language: create(:language, :inglés)) }

  def search(word, context)
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: word, context_sentence: context }, headers: headers
  end

  # el selector reusa la primera guardada (como si se hubiera equivocado) y el usuario la rechaza
  def reject_reused(context)
    allow(SensePicker).to receive(:pick_sense) { |candidates:, **| [ candidates.first, { "picker_choice" => 1 } ] }
    search("banco", context)
    post "/api/v1/captured_terms/#{CapturedTerm.last.id}/other_sense", headers: headers
  end

  it "se encola al crear una acepción nueva cuando ya había candidatas" do
    search("banco", "Me senté en el banco del parque.") # primera acepción: sin candidatas, igual se encola
    expect(SenseDedupeJob).to have_been_enqueued.with(Sense.last.id, nil, "Me senté en el banco del parque.")
  end

  it "se encola cuando la entrada y el ejemplo ya están guardados (si fusiona antes, apuntarían a una acepción borrada)" do
    seen = nil
    allow(SenseDedupeJob).to receive(:perform_later) do |id|
      seen = [ CapturedTerm.where(sense_id: id).exists?, SenseExample.where(sense_id: id).exists? ]
    end
    search("banco", "Me senté en el banco del parque.")
    expect(seen).to eq([ true, true ])
  end

  it "rechazo equivocado: la acepción nueva era la misma, se fusiona en la vieja y no queda duplicado" do
    search("banco", "Me senté en el banco del parque.")
    original = Sense.last
    term = CapturedTerm.last
    term.add_to_list!
    reject_reused("Había un banco de madera junto al lago.")
    duplicate = Sense.last
    expect(duplicate).not_to eq(original)
    new_term = CapturedTerm.find(json[:captured_term][:id])

    expect(SenseDedupeJob).to have_been_enqueued.with(duplicate.id, original.id, "Había un banco de madera junto al lago.")
    allow(SensePicker).to receive(:find_duplicate).and_return(1)
    SenseDedupeJob.perform_now(duplicate.id, original.id, "Había un banco de madera junto al lago.")
    expect(SensePicker).to have_received(:find_duplicate)
      .with(duplicate, [ original ], rejected: { sense: original, sentence: "Había un banco de madera junto al lago." })

    # no se borra: queda como historia, apuntando a la que la absorbió, y ya no es candidata
    duplicate.reload
    expect([ duplicate.merged_into, duplicate.merged_at.present? ]).to eq([ original, true ])
    expect(duplicate.merge_meta).to include("choice" => 1, "candidates" => [ original.id ], "rejected_id" => original.id,
                                            "sentence" => "Había un banco de madera junto al lago.")
    expect(duplicate.sense_examples_count).to eq(0)
    expect(Sense.candidates_for("banco", language: original.language, context: "el banco")).to eq([ original ])
    expect { SenseDedupeJob.perform_now(duplicate.id) }.not_to raise_error
    expect(original.reload.sense_examples.pluck(:sentence))
      .to contain_exactly("Me senté en el banco del parque.", "Había un banco de madera junto al lago.")
    expect(original.sense_examples_count).to eq(2)
    # tus dos entradas de la misma acepción se juntan en la vieja, con todas sus búsquedas
    expect(CapturedTerm.exists?(new_term.id)).to be(false)
    expect(term.reload.sense).to eq(original)
    expect(term).to be_state_on_list
    expect(term.ai_responses.count).to eq(2)
    expect(term.ai_responses.map { |r| r.meta["sense_id"] }.uniq).to eq([ original.id ])
  end

  it "se encola recién después del commit (el rechazo corre dentro de un lock)" do
    expect(SenseDedupeJob.enqueue_after_transaction_commit).to be(true)
  end

  it "si Haiku dice que es otra acepción, no toca nada" do
    search("banco", "Me senté en el banco del parque.")
    reject_reused("Fui al banco a sacar dinero.")
    allow(SensePicker).to receive(:find_duplicate).and_return(0)

    expect { SenseDedupeJob.perform_now(Sense.last.id) }.not_to change(Sense, :count)
  end

  it "si la API falla, no fusiona" do
    search("banco", "Me senté en el banco del parque.")
    reject_reused("Fui al banco a sacar dinero.")
    allow(SensePicker).to receive(:find_duplicate).and_raise("overloaded")

    expect { SenseDedupeJob.perform_now(Sense.last.id) }.not_to change(Sense, :count)
  end

  it "solo compara con el mismo lema: 'onda' no se fusiona con 'qué onda'" do
    create(:sense, language: user_language.language, text: "qué onda")
    onda = create(:sense, language: user_language.language, text: "onda")
    expect(SensePicker).not_to receive(:find_duplicate)

    SenseDedupeJob.perform_now(onda.id)
  end

  it "la entrada de otro usuario también pasa a la acepción vieja" do
    nat = Language.find_by(code: "en")
    old = create(:sense, language: user_language.language, native: nat)
    dup = create(:sense, language: user_language.language, native: nat)
    other = create(:user)
    term = CapturedTerm.create!(user: other, language: user_language.language, term: "banco", sense: dup)
    allow(SensePicker).to receive(:find_duplicate).and_return(1)

    SenseDedupeJob.perform_now(dup.id)
    expect(term.reload.sense).to eq(old)
  end

  it "dos entradas de un usuario se juntan en la más vieja, y una captura viva rescata una descartada" do
    lang = user_language.language
    old = create(:sense, language: lang)
    dup = create(:sense, language: lang)
    older = CapturedTerm.create!(user: user, language: lang, term: "banco", form: "bancos", sense: dup, created_at: 2.days.ago)
    newer = CapturedTerm.create!(user: user, language: lang, term: "banco", sense: old, state: :discarded)
    allow(SensePicker).to receive(:find_duplicate).and_return(1)

    SenseDedupeJob.perform_now(dup.id)
    expect(CapturedTerm.exists?(newer.id)).to be(false)
    expect(older.reload).to have_attributes(sense_id: old.id, form: "bancos", state: "captured")
  end

  it "los nativos que la vieja no tenía se traducen de nuevo (spec/requests/sense_translation_pairs_spec.rb)" do
    en = Language.find_by(code: "en")
    fr = create(:language, :francés)
    old = create(:sense, language: user_language.language, native: en)
    dup = create(:sense, language: user_language.language, native: en, data: { "dup" => true })
    dup.translate!(fr, { "fr" => true }, of: dup.data)
    allow(SensePicker).to receive(:find_duplicate).and_return(1)

    SenseDedupeJob.perform_now(dup.id)
    expect(old.translations.pluck(:native_language_id)).to contain_exactly(en.id, fr.id)
    expect(old.translation_for(fr).data).not_to include("fr")
  end
end
