# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Spec/UnexplainedInvalid" do
  it "flags invalidity assertions that never look at the errors" do
    found = offenses("Spec/UnexplainedInvalid", <<~RUBY, path: "spec/models/expense_spec.rb")
      RSpec.describe Expense do
        it "needs an amount" do
          expect(build(:expense, amount: nil)).not_to be_valid
        end

        it "needs a currency" do
          expect(build(:expense, currency: nil).valid?).to be(false)
        end

        it "refuses to save" do
          expect { create(:expense, team: nil) }.to raise_error(ActiveRecord::RecordInvalid)
        end

        subject { build(:expense, amount: -1) }
        it { is_expected.to be_invalid }
      end
    RUBY
    expect(lines_of(found)).to eq [3, 7, 11, 15]
  end

  it "leaves a plain class with its own valid? alone, but not a model" do
    others = {
      "lib/url.rb" => "class Url\n  def initialize(value) = @value = value\n  def valid? = !@value.empty?\nend\n",
      "app/models/expense.rb" => "class Expense < ApplicationRecord\n  validates :amount, presence: true\nend\n"
    }
    url = offenses("Spec/UnexplainedInvalid", <<~RUBY, path: "spec/lib/url_spec.rb", others:)
      RSpec.describe Url do
        it { expect(described_class.new("").valid?).to be false }
      end
    RUBY
    expense = offenses("Spec/UnexplainedInvalid", <<~RUBY, path: "spec/models/expense_spec.rb", others:)
      RSpec.describe Expense do
        it { expect(build(:expense, amount: nil)).not_to be_valid }
      end
    RUBY
    expect([url.size, expense.size]).to eq [0, 1]
  end

  it "accepts examples that check which error was raised" do
    found = offenses("Spec/UnexplainedInvalid", <<~RUBY, path: "spec/models/expense_spec.rb")
      RSpec.describe Expense do
        it "needs an amount" do
          expense = build(:expense, amount: nil)
          expect(expense).not_to be_valid
          expect(expense.errors[:amount]).to include("can't be blank")
        end

        it "names the failed validation" do
          expect { create(:expense, team: nil) }.to raise_error(ActiveRecord::RecordInvalid, /Team must exist/)
        end

        it "keeps working for records that fail validation" do
          expense.update_columns(currency: "xx")
          expect(expense.reload).not_to be_valid
          post approve_path(expense)
          expect(expense.reload).to be_approved
        end

        it "is valid" do
          expect(build(:expense)).to be_valid
        end
      end
    RUBY
    expect(found).to be_empty
  end
end
