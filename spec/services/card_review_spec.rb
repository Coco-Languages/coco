require "rails_helper"

RSpec.describe CardReview do
  let(:spanish) { create(:language, :español) }
  let(:english) { create(:language, :inglés) }
  let(:card) { { "front" => "I'm hungry", "back" => "Tengo hambre", "hint" => nil, "note" => nil } }

  def api_returns(output, stop = "end_turn")
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    body = { "content" => [ { "type" => "text", "text" => output.to_json } ], "usage" => { "output_tokens" => 30 }, "stop_reason" => stop }
    allow(HTTParty).to receive(:post).and_return(double(code: 200, body: body.to_json))
  end

  def review(input = card)
    described_class.review(input, target_language: spanish, native_language: english)
  end

  it "en test la carta está bien" do
    expect(review).to include("ok" => true, "card" => card)
  end

  it "en la vista previa, una sugerencia enlatada, sin llamar a la IA" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(Coco).to receive(:preview?).and_return(true)
    expect(HTTParty).not_to receive(:post)
    expect(review).to include("ok" => false, "reason" => include("Prueba sin IA"), "card" => include("back" => "Tengo hambre (Coco)"))
  end

  it "devuelve la sugerencia con su razón" do
    api_returns("ok" => false, "reason" => "Hambre is a noun here.", "front" => "I'm hungry", "back" => "Tengo hambre",
                "hint" => nil, "note" => "Muy común.")
    result = review(card.merge("back" => "Estoy hambre"))
    expect(result).to include("ok" => false, "reason" => "Hambre is a noun here.")
    expect(result["card"]).to eq(card.merge("note" => "Muy común."))
    expect(result["meta"]).to include("model" => "claude-haiku-5-5")
  end

  it "ok: false sin nada que elegir (la misma carta, o sin dorso) no cuenta como revisada" do
    [ card, card.merge("back" => " "), card.merge("front" => "") ].each do |suggested|
      api_returns("ok" => false, "reason" => "Algo.", **suggested)
      result = review
      expect(result).to include("ok" => true, "card" => card, "meta" => include("error" => "unusable_suggestion"))
      expect(described_class.history(result, card)["checked"]).to be(false)
    end
  end

  it "una respuesta cortada o rechazada no cuenta como revisada, aunque diga ok" do
    %w[max_tokens refusal].each do |stop|
      api_returns({ "ok" => true, "reason" => nil, **card }, stop)
      expect(review["meta"]["error"]).to eq("stop_#{stop}")
    end
  end

  it "los errores no llevan el texto de la carta: ni a los logs, ni a Sentry, ni a la carta" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    allow(described_class).to receive(:sleep)
    seen = []
    allow(Rails.logger).to receive(:warn) { |line| seen << line }
    allow(Rails.logger).to receive(:info) { |line| seen << line }
    allow(Rails.error).to receive(:report) { |error, **| seen << error.message << error.cause.inspect }
    broken = { "content" => [ { "type" => "text", "text" => "Tengo hambre" } ], "stop_reason" => "end_turn" }.to_json
    errors = [ [ 400, "Tengo hambre" ], [ 529, "Tengo hambre" ], [ 200, "Tengo hambre" ], [ 200, broken ] ].map do |code, body|
      allow(HTTParty).to receive(:post).and_return(double(code: code, body: body))
      review["meta"]["error"]
    end
    expect(errors).to eq(%w[http_400 http_529 JSON::ParserError JSON::ParserError])
    expect(seen).to include("http_400", "nil")
    expect(seen.join).not_to include("hambre")
  end

  it "nunca lanza: con un error se guarda tal cual, y no cuenta como revisada" do
    allow(Rails.env).to receive(:test?).and_return(false)
    allow(AiDictionary).to receive(:api_key).and_return("key")
    allow(HTTParty).to receive(:post).and_raise(Net::ReadTimeout)
    result = review
    expect(result).to include("ok" => true, "card" => card)
    expect(result["meta"]["error"]).to include("Net::ReadTimeout")
    expect(result["meta"]["attempts"]).to eq(2)
    expect(described_class.history(result, card)).to include("checked" => false)
    expect(described_class.history(result, card)).not_to have_key("prompt_version")
  end

  describe "un reintento, solo para errores pasajeros" do
    let(:ok_body) { { "content" => [ { "type" => "text", "text" => { "ok" => true, **card }.to_json } ], "stop_reason" => "end_turn" }.to_json }

    before do
      allow(Rails.env).to receive(:test?).and_return(false)
      allow(AiDictionary).to receive(:api_key).and_return("key")
      allow(described_class).to receive(:sleep)
    end

    it "un timeout y luego bien: revisada, con 2 intentos" do
      calls = 0
      allow(HTTParty).to receive(:post) do
        calls += 1
        raise Net::ReadTimeout if calls == 1

        double(code: 200, body: ok_body)
      end
      result = review
      expect(result["meta"]).to include("attempts" => 2)
      expect(result["meta"]).not_to have_key("error")
    end

    it "sobrecarga (529) dos veces: se guarda tal cual tras 2 intentos, no 3" do
      allow(HTTParty).to receive(:post).and_return(double(code: 529, body: "overloaded"))
      result = review
      expect(HTTParty).to have_received(:post).twice
      expect(result["meta"]).to include("attempts" => 2, "error" => include("529"))
    end

    it "un 400 no se reintenta" do
      allow(HTTParty).to receive(:post).and_return(double(code: 400, body: "bad"))
      expect(review["meta"]).to include("attempts" => 1)
      expect(HTTParty).to have_received(:post).once
    end

    it "una respuesta rara no se reintenta" do
      allow(HTTParty).to receive(:post).and_return(double(code: 200, body: { "content" => [ { "type" => "text", "text" => "{no es json, trae Tengo hambre" } ], "stop_reason" => "end_turn" }.to_json))
      expect(review["meta"]).to include("attempts" => 1)
      expect(HTTParty).to have_received(:post).once
    end
  end
end
