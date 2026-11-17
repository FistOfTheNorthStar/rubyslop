require "rails_helper"

RSpec.describe "Api::V1::Expenses", type: :request do
  let(:team) { create(:team) }
  let(:admin) { create(:member, :admin, team: team) }
  let(:member) { create(:member, team: team) }
  let(:headers) { auth_headers(member) }

  describe "authentication" do
    it "rejects missing token" do
      get "/api/v1/expenses"
      expect(response).to have_http_status(:unauthorized)
      expect(json["error"]).to be_present
    end

    it "rejects bad token" do
      get "/api/v1/expenses", headers: { "Authorization" => "Bearer nope" }
      expect(response).to have_http_status(:unauthorized)
    end

    it "rejects non-bearer scheme" do
      get "/api/v1/expenses", headers: { "Authorization" => "Basic #{member.api_token}" }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "GET /api/v1/expenses" do
    it "lists own expenses for members, all team expenses for admins, never other teams'" do
      mine = create(:expense, member: member)
      colleague = create(:expense, member: create(:member, team: team))
      create(:expense)

      get "/api/v1/expenses", headers: headers
      expect(json.map { |e| e["id"] }).to eq [ mine.id ]

      get "/api/v1/expenses", headers: auth_headers(admin)
      expect(json.map { |e| e["id"] }).to contain_exactly(mine.id, colleague.id)
    end

    it "filters by status" do
      create(:expense, member: member)
      approved = create(:expense, :approved, member: member)
      get "/api/v1/expenses", params: { status: "approved" }, headers: headers
      expect(json.map { |e| e["id"] }).to eq [ approved.id ]
    end
  end

  describe "GET /api/v1/expenses/:id" do
    it "shows own expense" do
      e = create(:expense, member: member)
      get "/api/v1/expenses/#{e.id}", headers: headers
      expect(response).to have_http_status(:ok)
      expect(json).to include("id" => e.id, "amount_cents" => 1250, "status" => "pending")
    end

    it "404s for other teams and for colleagues' expenses (non-admin)" do
      get "/api/v1/expenses/#{create(:expense).id}", headers: headers
      expect(response).to have_http_status(:not_found)
      get "/api/v1/expenses/#{create(:expense, member: create(:member, team: team)).id}", headers: headers
      expect(response).to have_http_status(:not_found)
    end

    it "lets admins see colleagues' expenses" do
      e = create(:expense, member: member)
      get "/api/v1/expenses/#{e.id}", headers: auth_headers(admin)
      expect(response).to have_http_status(:ok)
    end
  end

  describe "POST /api/v1/expenses" do
    let(:valid) { { expense: { amount_cents: 500, currency: "usd", description: "Taxi", receipt_url: "https://r.test/1" } } }

    it "creates a pending expense for the current member, ignoring status/member params" do
      post "/api/v1/expenses", params: valid.deep_merge(expense: { status: "approved", member_id: admin.id }), headers: headers, as: :json
      expect(response).to have_http_status(:created)
      expect(json).to include("status" => "pending", "currency" => "USD", "member_id" => member.id)
    end

    it "returns validation errors" do
      post "/api/v1/expenses", params: { expense: { amount_cents: -1, currency: "x", description: "" } }, headers: headers, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["details"].keys).to include("amount_cents", "currency", "description")
    end

    it "returns 400 without expense key" do
      post "/api/v1/expenses", params: {}, headers: headers, as: :json
      expect(response).to have_http_status(:bad_request)
    end
  end

  describe "PATCH /api/v1/expenses/:id" do
    it "updates own pending expense" do
      e = create(:expense, member: member)
      patch "/api/v1/expenses/#{e.id}", params: { expense: { description: "New" } }, headers: headers, as: :json
      expect(response).to have_http_status(:ok)
      expect(e.reload.description).to eq "New"
    end

    it "does not allow status changes through update" do
      e = create(:expense, member: member)
      patch "/api/v1/expenses/#{e.id}", params: { expense: { status: "approved" } }, headers: headers, as: :json
      expect(e.reload).to be_pending
    end

    it "conflicts when not pending" do
      e = create(:expense, :approved, member: member)
      patch "/api/v1/expenses/#{e.id}", params: { expense: { description: "x" } }, headers: headers, as: :json
      expect(response).to have_http_status(:conflict)
    end

    it "validates" do
      e = create(:expense, member: member)
      patch "/api/v1/expenses/#{e.id}", params: { expense: { amount_cents: 0 } }, headers: headers, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "forbids non-owner non-admin in same team" do
      other = create(:member, team: team)
      e = create(:expense, member: other)
      patch "/api/v1/expenses/#{e.id}", params: { expense: { description: "x" } }, headers: headers, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "DELETE /api/v1/expenses/:id" do
    it "deletes own expense" do
      e = create(:expense, member: member)
      expect { delete "/api/v1/expenses/#{e.id}", headers: headers }.to change(Expense, :count).by(-1)
      expect(response).to have_http_status(:no_content)
    end

    it "lets admins delete team expenses" do
      e = create(:expense, member: member)
      delete "/api/v1/expenses/#{e.id}", headers: auth_headers(admin)
      expect(response).to have_http_status(:no_content)
    end

    it "404s for other teams" do
      delete "/api/v1/expenses/#{create(:expense).id}", headers: auth_headers(admin)
      expect(response).to have_http_status(:not_found)
    end
  end

  %w[approve reject].each do |action|
    describe "POST /api/v1/expenses/:id/#{action}" do
      let(:expense) { create(:expense, member: member) }
      let(:expected) { action == "approve" ? "approved" : "rejected" }

      it "lets a team admin #{action}" do
        post "/api/v1/expenses/#{expense.id}/#{action}", headers: auth_headers(admin)
        expect(response).to have_http_status(:ok)
        expect(expense.reload.status).to eq expected
      end

      it "forbids regular members, including the owner" do
        post "/api/v1/expenses/#{expense.id}/#{action}", headers: headers
        expect(response).to have_http_status(:forbidden)
        expect(expense.reload).to be_pending
      end

      it "404s for admins of another team" do
        post "/api/v1/expenses/#{expense.id}/#{action}", headers: auth_headers(create(:member, :admin))
        expect(response).to have_http_status(:not_found)
        expect(expense.reload).to be_pending
      end

      it "conflicts when already decided" do
        expense.update!(status: "rejected")
        post "/api/v1/expenses/#{expense.id}/#{action}", headers: auth_headers(admin)
        expect(response).to have_http_status(:conflict)
      end
    end
  end
end
