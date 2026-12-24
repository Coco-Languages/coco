require "rails_helper"

RSpec.describe SharedDefinition do
  let(:user) { create(:user) }
  let(:es) { Language.find_by(code: "es") || create(:language, :español) }
  let(:en) { Language.find_by(code: "en") || create(:language, :inglés) }
  let(:data) { { "short_gloss" => "bank", "primary_meaning" => "a bank" } }

  it "guarda la acepción de ese momento y no la sigue cuando se fusiona" do
    sense = create(:sense, text: "banco")
    older = create(:sense, text: "banco")
    term = CapturedTerm.create!(user: user, language: es, term: "banco", sense: sense)
    shared = described_class.snapshot!(user: user, term: term, data: data, word: "banco", context: "Fui al banco.",
                                       language: es, native_language: en)
    expect(shared.sense).to eq(sense)

    sense.update!(merged_into_id: older.id, merged_at: Time.current)
    expect(shared.reload.sense_id).to eq(sense.id)
  end

  it "sin acepción, sense_id queda vacío" do
    term = CapturedTerm.create!(user: user, language: es, term: "banco")
    shared = described_class.snapshot!(user: user, term: term, data: data, word: "banco", context: nil,
                                       language: es, native_language: en)
    expect(shared.sense_id).to be_nil
  end
end
