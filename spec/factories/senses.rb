FactoryBot.define do
  # Una acepción del lema `text`, traducida a `native` (o a ninguno: nativo nil).
  factory :sense do
    transient do
      text { "banco" }
      native { nil }
    end
    language { Language.find_by(code: "es") || create(:language, :español) }
    lemma { Lemma.for!(language, text) }
    data { {} }
    after(:create) { |sense, ctx| sense.translate!(ctx.native, sense.data) }
  end
end
