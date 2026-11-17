require "rails_helper"

RSpec.describe Team do
  it { expect(build(:team)).to be_valid }
  it "requires a name" do
    expect(build(:team, name: "")).not_to be_valid
  end
  it "exposes expenses through members" do
    expense = create(:expense)
    expect(expense.member.team.expenses).to contain_exactly(expense)
  end
end
