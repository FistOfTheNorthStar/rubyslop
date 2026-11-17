require "rails_helper"

RSpec.describe Member do
  it "generates an api token and defaults to member role" do
    m = create(:member)
    expect(m.api_token).to be_present
    expect(m).to be_member
  end

  it "normalizes and validates email" do
    expect(create(:member, email: "  Foo@Example.COM ").email).to eq "foo@example.com"
    expect(build(:member, email: "nope")).not_to be_valid
  end

  it "requires unique email" do
    create(:member, email: "a@example.com")
    expect(build(:member, email: "A@example.com")).not_to be_valid
  end

  it "rejects unknown roles" do
    expect { build(:member, role: "boss") }.to raise_error(ArgumentError)
  end

  it "supports admin role" do
    expect(build(:member, :admin)).to be_admin
  end
end
