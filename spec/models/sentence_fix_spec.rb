require "rails_helper"

# «¿cómo digo?»: la IA corrige las erratas de tu oración en la misma llamada (corrected_sentence); la
# carta usa la corregida y se enseña qué cambió (Michael, 29/12/2026, carta 108: «Put it their»).
RSpec.describe SentenceFix do
  def fix(sentence, corrected, detected_case: "native_language")
    described_class.new(sentence, { "detected_case" => detected_case, "corrected_sentence" => corrected })
  end

  it "usa la corregida y dice qué cambió" do
    result = fix("Put it their to jog your memory", "Put it there to jog your memory")
    expect(result).to be_fixed
    expect(result.sentence).to eq("Put it there to jog your memory")
    expect(result.summary).to eq("their → there")
    expect(result.as_json).to eq("sentence" => "Put it there to jog your memory", "changes" => [ { "from" => "their", "to" => "there" } ])
  end

  it "sin nada que corregir, tu oración tal cual" do
    [ "", "  ", nil, "Put it there", "  Put it  there " ].each do |corrected|
      result = fix(" Put it there ", corrected)
      expect(result).not_to be_fixed
      expect(result.sentence).to eq("Put it there")
      expect(result.changes).to eq([])
      expect(result.as_json).to be_nil
    end
  end

  it "una palabra que entra o sale se enseña con la de al lado" do
    expect(fix("I went store today", "I went to the store today").summary).to eq("went → went to the")
    expect(fix("store is far", "the store is far").summary).to eq("store → the store")
    expect(fix("it is the the best", "it is the best").summary).to eq("the the → the")
  end

  it "varias erratas, cada una en su tramo" do
    result = fix("Their going to the park and there dog is to big", "They're going to the park and their dog is too big")
    expect(result.summary).to eq("Their → They're, there → their, to → too")
  end

  it "si la IA reescribió la oración en vez de corregirla, se queda la tuya" do
    result = fix("Put it their to jog your memory", "Leave it there so you remember")
    expect(result).not_to be_fixed
    expect(result.sentence).to eq("Put it their to jog your memory")
  end

  it "solo en «¿cómo digo?», y solo con oración" do
    expect(fix("Put it their", "Put it there", detected_case: "target_language")).not_to be_fixed
    expect(fix("", "Put it there")).not_to be_fixed
    expect(described_class.new("Put it their", nil).sentence).to eq("Put it their") # respuesta vieja, sin el campo
  end
end
