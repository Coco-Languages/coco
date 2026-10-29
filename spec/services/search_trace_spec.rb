require "rails_helper"

RSpec.describe SearchTrace do
  def trace(meta)
    described_class.new(AiResponse.new(meta: meta, created_at: Time.current))
  end

  it "lee el camino de meta" do
    expect(trace("recycled_from" => 1, "model" => "claude-sonnet-5-5").path).to eq(:recycled)
    expect(trace("reused_sense" => true).path).to eq(:reused)
    expect(trace("reused_sense" => true, "translator_model" => "claude-haiku-5-5").path).to eq(:reused_translated)
    expect(trace("late_picker_choice" => 2).path).to eq(:late_pick)
    expect(trace("model" => "claude-sonnet-5-5").path).to eq(:no_sense)
  end

  it "suma las llamadas que hubo (una reciclada no llamó a nadie)" do
    t = trace("picker_model" => "claude-haiku-5-5", "picker_seconds" => 0.8, "model" => "claude-sonnet-5-5", "seconds" => 4.25,
              "usage" => { "input_tokens" => 10, "output_tokens" => 20 })
    expect(t.calls.map { |c| [ c[:step], c[:model] ] }).to eq([ [ :picker, "haiku-5-5" ], [ :full, "sonnet-5-5" ] ])
    expect(t.seconds).to eq(5.1)
    expect(trace("recycled_from" => 1, "model" => "claude-sonnet-5-5", "seconds" => 4).calls).to be_empty
  end
end
