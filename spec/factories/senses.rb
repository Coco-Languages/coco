FactoryBot.define do
  # Una acepción del lema `text` (data: la parte en idioma meta), traducida a `native` (o a ninguno:
  # nativo nil) con `translation` (la parte de ese nativo, la forma de Sense.native_part).
  factory :sense do
    transient do
      text { "banco" }
      native { nil }
      translation { {} }
    end
    language { Language.find_by(code: "es") || create(:language, :español) }
    lemma { Lemma.for!(language, text) }
    data { {} }
    after(:create) { |sense, ctx| sense.translate!(ctx.native, ctx.translation, of: sense.data) }
  end
end
