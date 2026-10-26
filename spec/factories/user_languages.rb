FactoryBot.define do
  factory :user_language do
    trait :student do
      user { User.first || association(:user) }
      language { create(:language, :chino) }
      native { false }
      active { true }
    end
  end
end
