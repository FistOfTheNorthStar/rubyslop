FactoryBot.define do
  factory :member do
    team
    sequence(:email) { |n| "member#{n}@example.com" }
    role { "member" }

    trait(:admin) { role { "admin" } }
  end
end
