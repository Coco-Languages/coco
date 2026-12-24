FactoryBot.define do
  # create(:content, user: u, language: l): un contenido en la biblioteca de u (input, como al pegarlo)
  factory :content do
    transient do
      user { nil }
      kind { "input" }
    end

    language
    body { "Hola, ¿qué tal?" }
    added_by { user }

    after(:build) do |content, factory|
      content.user_contents.build(user: factory.user, kind: factory.kind) if factory.user
    end
  end
end
