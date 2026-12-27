require "rails_helper"

RSpec.describe FullDefinitionFronts do
  let(:user_language) { create(:user_language, :student, user: create(:user)) }

  def card(front:, type: :definition, term: "rendija")
    entry = user_language.captured_terms.create!(user: user_language.user, term: term, state: :learned)
    search = entry.ai_responses.create!(question: nil, meta: {}, response_json: {
      "detected_case" => "target_language", "lemma" => term, "short_gloss" => { "disambiguator" => "abertura estrecha", "translation" => "crack" },
      "meaning" => { "target_language_version" => { "primary_meaning" => "Espacio estrecho; por la rendija pasa la luz." } } })
    user_language.flashcards.create!(captured_term: entry, ai_response: search, card_type: type, front: front, back: term)
  end

  def run(**) = StringIO.new.tap { |out| described_class.run(out: out, **) }.string

  it "la vista previa no escribe; con apply cambia solo los frentes que nadie editó, y no toca el progreso" do
    old, edited, translation = card(front: "abertura estrecha"), card(front: "mi definición"), card(front: "abertura estrecha", type: :term_translation)
    own = user_language.flashcards.create!(card_type: :definition, front: "propia", back: "b")
    old.study("good")
    state = -> { old.reload.attributes.except("front", "updated_at") }
    before = state.call

    expect(run).to include("  - abertura estrecha\n  + Espacio estrecho; por la ___ pasa la luz.", "no se toca: carta #{edited.id}", "1 cambian, 2 no. Nada escrito")
    expect(old.reload.front).to eq("abertura estrecha")

    run(apply: true)
    expect([ old, edited, translation, own ].map { |c| c.reload.front })
      .to eq([ "Espacio estrecho; por la ___ pasa la luz.", "mi definición", "abertura estrecha", "propia" ])
    expect([ state.call, old.repetitions.count ]).to eq([ before, 1 ])
    expect(run(apply: true)).to include("0 cambian")
  end
end
