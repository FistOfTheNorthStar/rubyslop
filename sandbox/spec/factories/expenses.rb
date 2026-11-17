FactoryBot.define do
  factory :expense do
    member
    amount_cents { 1250 }
    currency { "EUR" }
    description { "Team lunch" }
    status { "pending" }

    trait(:approved) { status { "approved" } }
    trait(:rejected) { status { "rejected" } }
  end
end
