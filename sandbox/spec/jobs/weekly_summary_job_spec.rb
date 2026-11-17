require "rails_helper"

RSpec.describe WeeklySummaryJob do
  let(:converter) { CurrencyConverter.new(base_url: "https://rates.test") }
  let(:team) { create(:team) }
  let(:member) { create(:member, team: team) }

  it "is enqueued on the default queue" do
    expect { described_class.perform_later }.to have_enqueued_job.on_queue("default")
  end

  it "sums approved spend in EUR per team, ignoring other statuses and old expenses" do
    stub_request(:get, "https://rates.test/latest?base=USD&symbols=EUR")
      .to_return(body: { rates: { EUR: 0.9 } }.to_json)
    create(:expense, :approved, member: member, amount_cents: 1000)
    create(:expense, :approved, member: member, amount_cents: 1000, currency: "USD")
    create(:expense, :approved, member: member, amount_cents: 1000, currency: "USD")
    create(:expense, member: member, amount_cents: 9999)
    create(:expense, :approved, member: member, amount_cents: 9999, created_at: 2.weeks.ago)
    other = create(:expense, :approved, amount_cents: 700)

    result = described_class.perform_now(converter: converter)
    by_team = result.index_by { |s| s[:team_id] }

    expect(by_team[team.id][:approved_total_eur_cents]).to eq 2800
    expect(by_team[team.id][:unconverted_currencies]).to be_empty
    expect(by_team[other.member.team_id][:approved_total_eur_cents]).to eq 700
  end

  it "reports currencies that could not be converted when the API is down" do
    stub_request(:get, /rates.test/).to_timeout
    create(:expense, :approved, member: member, amount_cents: 1000)
    create(:expense, :approved, member: member, amount_cents: 500, currency: "USD")

    summary = described_class.perform_now(converter: converter).first
    expect(summary[:approved_total_eur_cents]).to eq 1000
    expect(summary[:unconverted_currencies]).to eq [ "USD" ]
  end

  it "returns zero for teams without spend" do
    team
    expect(described_class.perform_now(converter: converter).first[:approved_total_eur_cents]).to eq 0
  end
end
