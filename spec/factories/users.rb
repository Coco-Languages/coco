FactoryBot.define do
  factory :user do
    sequence(:email) { |n| "user#{n}@example.com" }
    name { "Usuario" }
    password { "12345678" }
  end
end
