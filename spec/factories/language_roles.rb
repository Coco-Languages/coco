FactoryBot.define do
  factory :language_role do
    trait :student do
      user { User.first || association(:user) }
      language { create(:language, :chino) }
      is_native { false }
      is_active { true }
      is_teacher { false }
    end
  end
end
