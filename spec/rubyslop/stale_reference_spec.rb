# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Comments/StaleReference" do
  it "flags a comment naming an identifier that was renamed" do
    found = offenses("Comments/StaleReference", <<~RUBY, path: "app/jobs/large_expense_job.rb")
      # Posts to Slack when an expense exceeds LARGE_EXPENSE_THRESHOLD_CENTS.
      class LargeExpenseJob
        THRESHOLD_CENTS = 50_000
        # why: retries come from retry_on in send_notificaton, not from Sidekiq.
        def send_notification = nil
      end
    RUBY
    expect(found.map(&:line)).to eq [1, 4]
    expect(found.first.message).to include("`LARGE_EXPENSE_THRESHOLD_CENTS`", "became `THRESHOLD_CENTS`")
    expect(found.last.message).to include("became `send_notification`")
  end

  it "accepts framework APIs, ENV names, identifiers defined elsewhere and code in strings" do
    found = offenses("Comments/StaleReference", <<~RUBY, path: "app/models/thing.rb", others: { "app/models/other.rb" => "THRESHOLD = 1\n" })
      # Uses `content_security_policy_nonce` and has_text? from Capybara;
      # credentials come from SMTP__USER_NAME. See https://x.io/user_name_docs and app/user_names.rb.
      # example payload: "last_action
      # THRESHOLD lives in other.rb and other_thing is fine.
      class Thing
        def content_security_policy = nil
        def last_action_at = nil
        def other_thing = nil
        def user_name = nil
      end
    RUBY
    expect(found).to be_empty
  end
end
