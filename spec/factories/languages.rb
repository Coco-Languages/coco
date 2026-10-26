FactoryBot.define do
  factory :language do
    trait(:inglés) { name { "Inglés" } ; unicode { "en" } }
    trait(:español) { name { "Español" } ; unicode { "es" } }
    trait(:chino) { name { "Mandarín" } ; unicode { "zh" } }
    trait(:francés) { name { "Frances" } ; unicode { "fr" } }
    trait(:italiano) { name { "Italiano" } ; unicode { "it" } }
  end
end
