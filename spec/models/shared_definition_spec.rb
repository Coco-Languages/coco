require "rails_helper"

RSpec.describe SharedDefinition do
  let(:user) { create(:user) }
  let(:es) { Language.find_by(code: "es") || create(:language, :español) }
  let(:en) { Language.find_by(code: "en") || create(:language, :inglés) }
  let(:data) { { "short_gloss" => "bank", "primary_meaning" => "a bank" } }

  def share(sense: nil, answer_data: data)
    response = AiResponse.create!(user: user, language: es, native_language: en, response_json: answer_data)
    answer = DictionaryLookup::Answer.new(data: answer_data, sense: sense, response: response)
    described_class.snapshot!(user: user, answer: answer, word: "banco", context: "Fui al banco.", language: es, native_language: en)
  end

  it "guarda la acepción de ese momento y no la sigue cuando se fusiona" do
    sense = create(:sense, text: "banco")
    older = create(:sense, text: "banco")
    shared = share(sense: sense)
    sense.merge_into!(older)
    expect(shared.reload.sense_id).to eq(sense.id)
    expect(sense.reload.merged_into).to eq(older)
  end

  it "sin acepción, sense_id queda vacío" do
    expect(share.sense_id).to be_nil
  end

  it "la misma explicación reusa el link; si la explicación cambió, es otro y el viejo no cambia" do
    first = share
    expect(share).to eq(first)
    expect(share(answer_data: data.merge("primary_meaning" => "another"))).not_to eq(first)
    expect(first.reload.response_json).to eq(data)
  end

  it "borrar la consulta no borra lo compartido" do
    shared = share
    shared.ai_response.destroy!
    expect(shared.reload).to have_attributes(ai_response_id: nil, response_json: data)
  end
end
