require "rails_helper"

RSpec.describe CardReview do
  let(:spanish) { create(:language, :español) }
  let(:english) { create(:language, :inglés) }
  let(:card) { { "front" => "I'm hungry", "back" => "Tengo hambre", "hint" => nil, "note" => nil } }

  def api_returns(output)
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    body = { "content" => [ { "type" => "text", "text" => output.to_json } ], "usage" => { "output_tokens" => 30 } }
    allow(HTTParty).to receive(:post).and_return(double(code: 200, body: body.to_json))
  end

  def review(input = card)
    described_class.review(input, target_language: spanish, native_language: english)
  end

  it "en test (o sin key) la carta está bien" do
    expect(review).to include("ok" => true, "card" => card)
  end

  it "devuelve la sugerencia con su razón" do
    api_returns("ok" => false, "reason" => "Hambre is a noun here.", "front" => "I'm hungry", "back" => "Tengo hambre",
                "hint" => nil, "note" => "Muy común.")
    result = review(card.merge("back" => "Estoy hambre"))
    expect(result).to include("ok" => false, "reason" => "Hambre is a noun here.")
    expect(result["card"]).to eq(card.merge("note" => "Muy común."))
    expect(result["meta"]).to include("model" => "claude-haiku-5-5")
  end

  it "ok: false con la misma carta no es una sugerencia" do
    api_returns("ok" => false, "reason" => "Looks fine.", **card.transform_keys(&:to_sym))
    expect(review["ok"]).to be(true)
  end

  it "nunca lanza: un error cuenta como bien y se guarda tal cual" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    allow(HTTParty).to receive(:post).and_raise(Net::ReadTimeout)
    result = review
    expect(result).to include("ok" => true, "card" => card)
    expect(result["meta"]["error"]).to include("Net::ReadTimeout")
  end
end
