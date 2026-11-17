require "rails_helper"

RSpec.describe Expense do
  it { expect(build(:expense)).to be_valid }
  it "defaults to pending" do
    expect(create(:expense)).to be_pending
  end

  it "validates amount" do
    expect(build(:expense, amount_cents: 0)).not_to be_valid
    expect(build(:expense, amount_cents: -5)).not_to be_valid
    expect(build(:expense, amount_cents: 1.5)).not_to be_valid
  end

  it "validates and normalizes currency" do
    expect(build(:expense, currency: "usd").currency).to eq "USD"
    expect(build(:expense, currency: "DOLLARS")).not_to be_valid
  end

  it "requires description" do
    expect(build(:expense, description: "")).not_to be_valid
  end

  it "validates receipt_url as http(s) when present" do
    expect(build(:expense, receipt_url: "https://x.test/r.png")).to be_valid
    expect(build(:expense, receipt_url: nil)).to be_valid
    expect(build(:expense, receipt_url: "javascript:alert(1)")).not_to be_valid
  end
end
