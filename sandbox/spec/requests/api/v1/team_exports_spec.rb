require "rails_helper"

RSpec.describe "Api::V1::TeamExports", type: :request do
  let(:team) { create(:team) }
  let(:admin) { create(:member, :admin, team: team) }
  let(:member) { create(:member, team: team) }
  let(:url) { "/api/v1/team/expenses_export" }

  it "exports only the team's approved expenses as CSV" do
    ok = create(:expense, :approved, member: member, description: 'Lunch, "big"')
    create(:expense, member: member, description: "pending one")
    create(:expense, :approved, description: "other team")

    get url, headers: auth_headers(admin)

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq "text/csv"
    lines = response.body.split("\r\n")
    expect(lines.first).to eq "id,member_email,amount_cents,currency,description,receipt_url,created_at"
    expect(lines.size).to eq 2
    expect(lines.last).to start_with("#{ok.id},#{member.email},1250,EUR,\"Lunch, \"\"big\"\"\"")
  end

  it "neutralises formula injection" do
    create(:expense, :approved, member: member, description: "=HYPERLINK(\"x\")")
    get url, headers: auth_headers(admin)
    expect(response.body).to include("'=HYPERLINK")
  end

  it "is admin only" do
    get url, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)
  end

  it "requires authentication" do
    get url
    expect(response).to have_http_status(:unauthorized)
  end
end
