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
    allow(SensePicker).to receive(:pick) { |candidates:, **| [ candidates.first, { "picker_choice" => 1 } ] }
    search("banco", context)
    post "/api/v1/captured_terms/#{CapturedTerm.last.id}/other_sense", headers: headers
  end

  it "se encola al crear una acepción nueva cuando ya había candidatas" do
    search("banco", "Me senté en el banco del parque.") # primera acepción: sin candidatas, igual se encola
    expect(SenseDedupeJob).to have_been_enqueued.with(Sense.last.id)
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

    allow(SensePicker).to receive(:same_sense).and_return(1)
    SenseDedupeJob.perform_now(duplicate.id)

    expect(Sense.exists?(duplicate.id)).to be(false)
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

  it "si Haiku dice que es otra acepción, no toca nada" do
    search("banco", "Me senté en el banco del parque.")
    reject_reused("Fui al banco a sacar dinero.")
    allow(SensePicker).to receive(:same_sense).and_return(0)

    expect { SenseDedupeJob.perform_now(Sense.last.id) }.not_to change(Sense, :count)
  end

  it "si la API falla, no fusiona" do
    search("banco", "Me senté en el banco del parque.")
    reject_reused("Fui al banco a sacar dinero.")
    allow(SensePicker).to receive(:same_sense).and_raise("overloaded")

    expect { SenseDedupeJob.perform_now(Sense.last.id) }.not_to change(Sense, :count)
  end

  it "solo compara con la misma unidad: 'onda' no se fusiona con 'qué onda'" do
    nat = Language.find_by(code: "en")
    Sense.create!(language: user_language.language, native_language: nat, unit: "qué onda", unit_key: "qué onda")
    onda = Sense.create!(language: user_language.language, native_language: nat, unit: "onda", unit_key: "onda")
    expect(SensePicker).not_to receive(:same_sense)

    SenseDedupeJob.perform_now(onda.id)
  end

  it "la entrada de otro usuario también pasa a la acepción vieja" do
    nat = Language.find_by(code: "en")
    old = Sense.create!(language: user_language.language, native_language: nat, unit: "banco", unit_key: "banco")
    dup = Sense.create!(language: user_language.language, native_language: nat, unit: "banco", unit_key: "banco")
    other = create(:user)
    term = CapturedTerm.create!(user: other, language: user_language.language, term: "banco", sense: dup)
    allow(SensePicker).to receive(:same_sense).and_return(1)

    SenseDedupeJob.perform_now(dup.id)
    expect(term.reload.sense).to eq(old)
  end
end
