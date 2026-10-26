FactoryBot.define do
  factory :language do
    trait(:inglés) { name { "Inglés" } ; code { "en" } }
    trait(:español) { name { "Español" } ; code { "es" } }
    trait(:chino) { name { "Mandarín" } ; code { "zh" } }
    trait(:francés) { name { "Frances" } ; code { "fr" } }
    trait(:italiano) { name { "Italiano" } ; code { "it" } }
  end
end
