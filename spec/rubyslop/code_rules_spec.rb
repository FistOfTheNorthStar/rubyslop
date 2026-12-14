# frozen_string_literal: true

require "spec_helper"

RSpec.describe "code rules" do
  describe "Errors/SwallowedException" do
    it "accepts a broad rescue the author already acknowledged with a RuboCop disable" do
      found = offenses("Errors/SwallowedException", <<~RUBY)
        detail = JSON.parse(body)["detail"] rescue nil # rubocop:disable Style/RescueModifier
        begin
          work
        rescue StandardError # rubocop:disable Lint/SuppressedException
        end
        other = JSON.parse(body) rescue nil # rubocop:disable Layout/LineLength
      RUBY
      expect(lines_of(found)).to eq [6]
    end

    it "flags a bare rescue that logs and returns a blank value" do
      found = offenses("Errors/SwallowedException", <<~RUBY)
        def totals
          api.totals
        rescue => e
          Rails.logger.error(e.message)
          []
        end
      RUBY
      expect(lines_of(found)).to eq [3]
    end

    it "flags `rescue nil` modifiers and rescues of Exception" do
      found = offenses("Errors/SwallowedException", <<~RUBY)
        data = JSON.parse(body) rescue nil
        begin
          work
        rescue Exception
        end
      RUBY
      expect(lines_of(found)).to eq [1, 4]
    end

    it "leaves specific rescues, re-raises, reporting and deliberate fallbacks alone" do
      found = offenses("Errors/SwallowedException", <<~RUBY)
        def a = work
        rescue JSON::ParserError
          nil
        def b = work
        rescue => e
          raise Error, e.message
        def c = work
        rescue StandardError => e
          Sentry.capture_exception(e)
          nil
        def d = work
        rescue StandardError
          "(unavailable)"
      RUBY
      expect(found).to eq []
    end

    it "leaves modifiers tested on the spot, cleanup in a reporting handler and specs alone" do
      found = offenses("Errors/SwallowedException", <<~RUBY)
        def fix(code, raw, path, queue)
          return code if (JSON.parse(code) rescue false)
          next if (File.ctime(path) rescue 0) == 0
          while (item = queue.pop(true) rescue nil)
            handle(item)
          end
        end
        def stop(pid)
          Timeout.timeout(5) { Process.wait(pid) }
        rescue Timeout::Error
          Sentry.capture_message("timeout")
          Process.kill("-TERM", pid) rescue nil
          nil
        end
      RUBY
      in_spec = offenses("Errors/SwallowedException", "it { expect { run rescue nil }.to change(Job, :count) }\n",
                         path: "spec/jobs/run_spec.rb")
      expect(found + in_spec).to eq []
    end

    it "still flags a silent rescue after a clause that re-raises, and a modifier used as a value" do
      found = offenses("Errors/SwallowedException", <<~RUBY)
        def move(entry)
          FileUtils.mv(entry.tmp, entry.path) rescue nil
          entry.save!
        rescue ArgumentError
          raise
        rescue => e
          nil
        end
      RUBY
      expect(lines_of(found)).to eq [2, 6]
    end
  end

  describe "Comments/NarratingComment" do
    it "flags a comment that repeats the next line" do
      found = offenses("Comments/NarratingComment", <<~RUBY)
        def run
          # Find the user by id
          user = User.find(id)
          # Check if the user is an admin
          return unless user.admin?
        end
      RUBY
      expect(lines_of(found)).to eq [2, 4]
    end

    it "keeps comments that explain why, labels, and multi-line notes" do
      found = offenses("Comments/NarratingComment", <<~RUBY)
        # FactoryBot
        config.include FactoryBot::Syntax::Methods
        # The users API returns 404 for archived users, so treat it as gone
        user = User.find(id)
        # Find the user by id. The API is slow,
        # so this is cached for a minute.
        user = User.find(id)
      RUBY
      expect(found).to eq []
    end

    it "only looks at app, lib and spec code by default" do
      found = offenses("Comments/NarratingComment", "# Find the user by id\nuser = User.find(id)\n",
                       path: "config/initializers/users.rb")
      expect(found).to eq []
    end
  end

  describe "Comments/AiVoice" do
    it "flags chat-voice phrases and edit logs" do
      found = offenses("Comments/AiVoice", <<~RUBY)
        # In a real application, you would cache this
        rates = fetch_rates
        # Updated to use the new client
        client = Client.new
        def total
          # Step 1: load the rows
          rows = load
        end
      RUBY
      expect(lines_of(found)).to eq [1, 3, 6]
      expect(found.first.message).to include("this is the real app")
    end

    it "ignores phrases on wrapped lines and step docs on method definitions" do
      found = offenses("Comments/AiVoice", <<~RUBY)
        # Decorating twice keeps the wrapper, so the
        # added methods stay reachable.
        def initialize(object) = super
        # Step 1: right password for a 2FA user, ask for the code.
        def prompt_for_otp = render(:otp)
      RUBY
      expect(found).to eq []
    end
  end

  describe "Placeholder/Value" do
    it "flags credential placeholders and example URLs in shipped code" do
      found = offenses("Placeholder/Value", <<~RUBY)
        API_KEY = ENV.fetch("API_KEY", "your_api_key_here")
        BASE = "https://api.example.com/v1"
        NAME = "Example Corp"
      RUBY
      expect(lines_of(found)).to eq [1, 2]
    end

    it "flags a placeholder written with spaces" do
      expect(lines_of(offenses("Placeholder/Value", %(PASSWORD = "your password"\nKEY = "YOUR API KEY"\n)))).to eq [1, 2]
    end

    it "leaves sentences that start like a placeholder alone" do
      found = offenses("Placeholder/Value", <<~RUBY)
        redirect_to root_path, notice: "Your password has been reset"
        flash[:notice] = "Your account was created."
        message = "Your email is confirmed"
      RUBY
      expect(found).to eq []
    end

    it "allows placeholders in specs" do
      found = offenses("Placeholder/Value", 'let(:email) { "a@example.com" }', path: "spec/models/user_spec.rb")
      expect(found).to eq []
    end
  end

  describe "Placeholder/Unfinished" do
    let(:base) { "class Exporter\n  def rows = raise NotImplementedError\nend\n" }

    it "flags an abstract method on a class nothing inherits from" do
      found = offenses("Placeholder/Unfinished", base, path: "app/services/exporter.rb")
      expect(found.map(&:message)).to eq ["Exporter raises NotImplementedError, but nothing in the project subclasses or includes it"]
    end

    it "accepts it once another file subclasses the class" do
      found = offenses("Placeholder/Unfinished", base, path: "app/services/exporter.rb",
                                                       others: { "app/services/csv_exporter.rb" => "class CsvExporter < Exporter; end" })
      expect(found).to eq []
    end

    it "flags TODO-implement comments" do
      found = offenses("Placeholder/Unfinished", "def sync\n  # TODO: implement the actual sync logic\nend\n")
      expect(lines_of(found)).to eq [2]
    end
  end

  describe "Ruby/PointlessSafeNavigation" do
    it "flags &. on values that cannot be nil" do
      found = offenses("Ruby/PointlessSafeNavigation", <<~RUBY)
        self&.name
        User.where(active: true)&.first
        user && user&.name
        a&.b&.c&.d
      RUBY
      expect(lines_of(found)).to eq [1, 2, 3, 4]
    end

    it "flags &. on a class or module, whatever its name looks like" do
      found = offenses("Ruby/PointlessSafeNavigation", "User&.first\nAPI&.get(1)\n",
                       others: { "lib/api.rb" => "module API\n  def self.get(id) = id\nend\n" })
      expect(lines_of(found)).to eq [1, 2]
    end

    it "leaves a constant that may hold nil alone" do
      found = offenses("Ruby/PointlessSafeNavigation", <<~RUBY)
        REDIS = ENV["REDIS_URL"] ? Client.new : nil
        REDIS&.get("a")
        Settings::CACHE&.clear
      RUBY
      expect(found).to eq []
    end

    it "leaves receiver-less calls (associations) alone" do
      expect(offenses("Ruby/PointlessSafeNavigation", "order&.timeline || super")).to eq []
      expect(offenses("Ruby/PointlessSafeNavigation", "IO.select([socket], nil, nil, 5)&.first")).to eq []
    end
  end

  describe "Ruby/BooleanComparison" do
    it "flags predicates compared with booleans, not arbitrary values" do
      found = offenses("Ruby/BooleanComparison", "user.admin? == true\ncontent == true\n")
      expect(lines_of(found)).to eq [1]
    end
  end

  describe "Structure/HollowService" do
    it "flags a service whose entry point is one expression" do
      found = offenses("Structure/HollowService", <<~RUBY, path: "app/services/approve_expense.rb")
        class ApproveExpense
          def initialize(expense) = @expense = expense
          def call
            @expense.update!(status: :approved)
          end
        end
      RUBY
      expect(found.map(&:message).first).to start_with("ApproveExpense#call wraps a single expression")
    end

    it "accepts a service with real steps" do
      found = offenses("Structure/HollowService", <<~RUBY, path: "app/services/approve_expense.rb")
        class ApproveExpense
          def call
            @expense.update!(status: :approved)
            notify
          end

          private

          def notify = Notifier.approved(@expense)
        end
      RUBY
      expect(found).to eq []
    end
  end
end
