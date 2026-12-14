# frozen_string_literal: true

require "spec_helper"

RSpec.describe "spec rules" do
  let(:spec_path) { "spec/services/converter_spec.rb" }
  let(:app_code) do
    {
      "app/services/converter.rb" => <<~RUBY,
        class Converter
          def convert(amount) = amount * rate
          private
          def rate = 2
        end
      RUBY
      "app/models/rate.rb" => "class Rate < ApplicationRecord; end"
    }
  end

  def spec_offenses(rule_id, source, **options)
    offenses(rule_id, source, path: spec_path, others: app_code, **options)
  end

  describe "Spec/CannotFail" do
    it "flags examples without assertions or with only weak ones" do
      found = spec_offenses("Spec/CannotFail", <<~RUBY)
        RSpec.describe Converter do
          it "converts" do
            subject.convert(1)
          end
          it "does not blow up" do
            expect { subject.convert(1) }.not_to raise_error
          end
          it "returns something" do
            expect(subject.convert(1)).to be_present
          end
          it "returns a hash" do
            expect(subject.to_h).to be_a(Hash)
          end
          it "is itself" do
            result = subject.convert(1)
            expect(result).to eq(result)
          end
        end
      RUBY
      expect(found.map(&:message)).to eq [
        "Example has no assertion; it passes as long as nothing raises",
        "Example only asserts `not_to raise_error`, which passes for almost any result; assert the actual outcome",
        "Example only asserts `to be_present`, which passes for almost any result; assert the actual outcome",
        "Example only asserts `to be_a`, which passes for almost any result; assert the actual outcome",
        "Example compares a value with itself"
      ]
    end

    it "accepts real assertions, predicates, specific types and helpers that assert" do
      found = spec_offenses("Spec/CannotFail", <<~RUBY)
        RSpec.describe Converter do
          def check_rows(rows) = rows.each { |row| check_row(row) }
          def check_row(row) = expect(row).to eq(1)

          it { expect(subject.convert(1)).to eq 2 }
          it { expect(subject.valid?).to be_truthy }
          it { expect(subject.type).to be_an_instance_of(ActiveModel::Type::Value) }
          it { expect { subject.convert(nil) }.to raise_error(NoMethodError) }
          it { check_rows([1]) }
          it("is pending") { skip "later" }
        end
      RUBY
      expect(found).to eq []
    end
  end

  describe "Spec/CannotFail, assertions outside the example or in another syntax" do
    it "accepts an expectation set in a hook of an enclosing group" do
      found = spec_offenses("Spec/CannotFail", <<~RUBY)
        RSpec.describe Converter do
          before { expect(Rate).to receive(:current).and_return(2) }
          context "with a rate" do
            after { expect(Rate.count).to eq 1 }
            it("converts") { subject.convert(1) }
          end
          it("converts again") { subject.convert(2) }
        end
      RUBY
      expect(found).to eq []
    end

    it "still flags an example whose hooks assert nothing" do
      found = spec_offenses("Spec/CannotFail", <<~RUBY)
        RSpec.describe Converter do
          before { allow(Rate).to receive(:current).and_return(2) }
          it("converts") { subject.convert(1) }
        end
      RUBY
      expect(lines_of(found)).to eq [3]
    end

    it "accepts the should syntax and Mocha expectations" do
      found = spec_offenses("Spec/CannotFail", <<~RUBY)
        RSpec.describe Converter do
          it("converts") { subject.convert(1).should eq(2) }
          it("is not zero") { subject.convert(1).should_not eq(0) }
          it "asks for the rate" do
            Rate.expects(:current).once
            subject.convert(1)
          end
        end
      RUBY
      expect(found).to eq []
    end
  end

  describe "Spec/CannotFail, assertions that only look real" do
    it "flags an expect without a matcher, any-error checks, literals and sizes that are never negative" do
      found = spec_offenses("Spec/CannotFail", <<~RUBY)
        RSpec.describe Converter do
          it "is valid" do
            expect(subject.valid?)
            expect(subject.convert(1)).to eq 2
          end
          it "raises" do
            expect { subject.convert(nil) }.to raise_error
          end
          it "raises something" do
            expect { subject.convert(nil) }.to raise_error(StandardError)
          end
          it "is false" do
            subject.convert(1)
            expect(false).to be_falsey
          end
          it "has rates" do
            expect(subject.rates.size).to be >= 0
          end
        end
      RUBY
      expect(found.map { |offense| [offense.line, offense.message] }).to eq [
        [3, "`expect(...)` without `.to`: nothing is asserted"],
        [6, "Example only asserts that some error is raised, which a typo's NoMethodError satisfies; name the error class"],
        [9, "Example only asserts that some error is raised, which a typo's NoMethodError satisfies; name the error class"],
        [12, "Example asserts on the literal `false`, not on anything the code produced"],
        [16, "Example only asserts `to be >= 0`, which passes for almost any result; assert the actual outcome"]
      ]
    end

    it "accepts named errors, error messages, literals compared with code and real size bounds" do
      found = spec_offenses("Spec/CannotFail", <<~RUBY)
        RSpec.describe Converter do
          it { expect { subject.convert(nil) }.to raise_error(/nil/) }
          it { expect { subject.convert(nil) }.to raise_error(StandardError, "no amount") }
          it { expect { subject.convert(nil) }.to raise_error.with_message("no amount") }
          it { expect { subject.convert(nil) }.to raise_error { |error| expect(error.amount).to be_nil } }
          it { expect(2).to eq(subject.convert(1)) }
          it { expect(subject.rates.size).to be >= 1 }
          it { expect(subject.balance).to be >= 0 }
        end
      RUBY
      expect(found).to eq []
    end
  end

  describe "Spec/AssertionMayNotRun" do
    it "flags examples whose assertions all sit in a rescue, a loop, a condition or a stub block" do
      found = spec_offenses("Spec/AssertionMayNotRun", <<~RUBY)
        RSpec.describe Converter do
          let(:rows) { subject.rows }

          it "reports the amount" do
            begin
              subject.convert(nil)
            rescue ArgumentError => e
              expect(e.message).to eq "no amount"
            end
          end
          it "converts every row" do
            rows.each { |row| expect(row.total).to eq 2 }
          end
          it "converts the first row" do
            expect(rows.first.total).to eq 2 if rows.any?
          end
          it "converts when there is a rate" do
            next unless Rate.exists?
            expect(subject.convert(1)).to eq 2
          end
          it "asks for the right currency" do
            allow(Rate).to receive(:for) { |currency| expect(currency).to eq "EUR" }
            subject.convert(1)
          end
          it "sends the tenant header" do
            stub_request(:get, "https://example.test").with { |request| expect(request.headers["X-Tenant"]).to eq "a" }
            subject.fetch
          end
          it "converts unless something goes wrong" do
            begin
              expect(subject.convert(1)).to eq 2
            rescue Exception => e
              warn e.message
            end
          end
        end
      RUBY
      expect(found.map { |offense| [offense.line, offense.message[/\A.*?(?=, so|, which|\z)/]] }).to eq [
        [7, "Every assertion is inside `rescue`"],
        [12, "Every assertion is inside a loop over `rows`"],
        [15, "Every assertion depends on `rows.any?`"],
        [18, "Every assertion depends on `Rate.exists?`"],
        [22, "Every assertion is inside a stub's block"],
        [26, "Every assertion is inside a stub's block"],
        [30, "Every assertion is inside a `begin` whose `rescue` also catches the failed expectation"]
      ]
    end

    it "leaves alone loops over known contents, guarded loops, both-branch assertions and mocks that must be called" do
      found = spec_offenses("Spec/AssertionMayNotRun", <<~RUBY)
        RSpec.describe Converter do
          let(:rows) { subject.rows }
          let(:amounts) { [1, 2] }

          it { [1, 2].each { |amount| expect(subject.convert(amount)).to eq amount * 2 } }
          it { amounts.each_with_index { |amount, i| expect(subject.convert(amount)).to eq (i + 1) * 2 } }
          it { Converter::CURRENCIES.each { |currency| expect(subject.rate_for(currency)).to eq 2 } }
          it { Array.new(2) { |i| i }.each { |amount| expect(subject.convert(amount)).to eq amount * 2 } }

          context "with rows collected by a hook" do
            let(:rows) { [] }
            before { rows << subject.rows.first }
            before { audit_log.concat([] << rows.size) }

            it { rows.each { |row| expect(row.total).to eq 2 } }
          end

          context "with amounts that an unrelated context empties" do
            it { amounts.each { |amount| expect(subject.convert(amount)).to eq amount * 2 } }

            context "when there are none" do
              let(:amounts) { [] }

              it { expect(subject.total(amounts)).to eq 0 }
            end
          end
          it "converts created rows" do
            created = create_list(:row, 2)
            created.each { |row| expect(row.total).to eq 2 }
          end
          it "converts every row" do
            expect(rows.size).to eq 2
            rows.each { |row| expect(row.total).to eq 2 }
          end
          it "depends on the platform" do
            if Rate.exists?
              expect(subject.convert(1)).to eq 2
            else
              expect(subject.convert(1)).to eq 1
            end
          end
          it "fails unless it raises" do
            begin
              subject.convert(nil)
              fail "expected an error"
            rescue ArgumentError => e
              expect(e.message).to eq "no amount"
            end
          end
          it "asks for the right currency" do
            expect(Rate).to receive(:for) { |currency| expect(currency).to eq "EUR" }
            subject.convert(1)
          end
          it "converts, tolerating a flaky rate service" do
            begin
              expect(subject.convert(1)).to eq 2
            rescue Timeout::Error, StandardError
              retry
            end
          end
          it "adds context to a failure" do
            begin
              expect(subject.convert(1)).to eq 2
            rescue Exception => e
              raise e, "rate was \#{subject.rate}"
            end
          end
          it "sends the tenant header" do
            stub = stub_request(:get, "https://example.test").with { |request| expect(request.headers["X-Tenant"]).to eq "a" }
            subject.fetch
            expect(stub).to have_been_requested
          end
        end
      RUBY
      expect(found).to eq []
    end
  end

  describe "Spec/AssertsStubbedValue" do
    it "flags asserting what a double was given, and stubs set up in a let" do
      found = spec_offenses("Spec/AssertsStubbedValue", <<~RUBY)
        RSpec.describe Converter do
          let(:rate) { instance_double(Rate, value: 2) }
          let(:api) { Api.new.tap { |api| allow(api).to receive(:fetch).and_return(3) } }

          it "has a value" do
            expect(rate.value).to eq 2
          end
          it "has a currency" do
            rate = double("rate", currency: "EUR")
            expect(rate.currency).to eq "EUR"
          end
          it "fetches" do
            expect(api.fetch).to eq 3
          end
        end
      RUBY
      expect(found.map(&:message)).to eq [
        "Asserts `rate.value`, a value this spec gave the double on line 2: it tests the double, not the code",
        "Asserts `rate.currency`, a value this spec gave the double on line 9: it tests the double, not the code",
        "Asserts `api.fetch`, which this spec stubbed on line 3: it tests the stub, not the code"
      ]
    end

    it "leaves alone doubles the code under test consumes and a let that replaces the double" do
      found = spec_offenses("Spec/AssertsStubbedValue", <<~RUBY)
        RSpec.describe Converter do
          let(:rate) { instance_double(Rate, value: 2) }

          it { expect(Converter.new(rate).convert(3)).to eq 6 }

          context "with a real rate" do
            let(:rate) { Rate.new(value: 2) }

            it { expect(rate.value).to eq 2 }
          end
        end
      RUBY
      expect(found).to eq []
    end

    it "flags asserting a stubbed return value, including stubs from a before hook" do
      found = spec_offenses("Spec/AssertsStubbedValue", <<~RUBY)
        RSpec.describe Converter do
          before { allow(Rate).to receive(:current).and_return(2) }

          it "uses the current rate" do
            expect(Rate.current).to eq 2
          end
          it "calls the mock itself" do
            expect(Rate).to receive(:refresh)
            Rate.refresh
          end
        end
      RUBY
      expect(found.map(&:message)).to eq [
        "Asserts `Rate.current`, which this spec stubbed on line 2: it tests the stub, not the code",
        "Calls `Rate.refresh` directly after mocking it on line 8: the mock satisfies itself"
      ]
    end

    it "accepts asserting a method whose stub calls the original" do
      found = spec_offenses("Spec/AssertsStubbedValue", <<~RUBY)
        RSpec.describe Converter do
          it "counts the calls" do
            allow(Rate).to receive(:current).and_call_original
            allow(Rate).to receive(:latest).and_wrap_original { |original| original.call }
            expect(Rate.current).to eq 2
            expect(Rate.latest).to eq 2
          end
        end
      RUBY
      expect(found).to eq []
    end

    it "accepts stubs that the code under test consumes" do
      found = spec_offenses("Spec/AssertsStubbedValue", <<~RUBY)
        RSpec.describe Converter do
          it "converts with the current rate" do
            allow(Rate).to receive(:current).and_return(2)
            expect(Converter.new.convert(3)).to eq 6
          end
        end
      RUBY
      expect(found).to eq []
    end
  end

  describe "Spec/StubsObjectUnderTest" do
    it "flags a stub on the object under test when the example then calls the stubbed method" do
      found = spec_offenses("Spec/StubsObjectUnderTest", <<~RUBY)
        RSpec.describe Converter do
          subject(:converter) { described_class.new }
          it "a" do
            allow(converter).to receive(:rate).and_return(3)
            allow(described_class).to receive(:new).and_return(converter)
            allow_any_instance_of(Converter).to receive(:rate)
            expect(described_class.new.rate).to eq 3
            expect(converter.rate).to eq 3
          end
        end
      RUBY
      expect(found.map(&:message)).to eq [
        "Stubs the subject (.rate) and then calls it: the example exercises the stub, not the code",
        "Stubs the described class (.new) and then calls it: the example exercises the stub, not the code",
        "Stubs every instance of the described class (.rate) and then calls it: the example exercises the stub, not the code"
      ]
    end

    it "leaves stubbed siblings, pass-through stubs and negative expectations alone" do
      found = spec_offenses("Spec/StubsObjectUnderTest", <<~RUBY)
        RSpec.describe Converter do
          subject(:converter) { described_class.new }
          it "converts with the configured rate" do
            allow(converter).to receive(:rate).and_return(3)
            expect(converter.convert(2)).to eq 6
          end
          it "spies" do
            allow(described_class).to receive(:new).and_call_original
            described_class.new
            expect(described_class).to have_received(:new)
          end
          it "skips the rate" do
            expect(converter).not_to receive(:rate)
            converter.rate
          end
          context "with a collaborator" do
            let(:fresh) { described_class.new.rate }
            it "builds a job" do
              allow(described_class).to receive(:new).and_return(double)
              Job.run
            end
          end
        end
      RUBY
      expect(found).to eq []
    end
  end

  describe "Spec/StubsInternalCode" do
    it "flags stubs and doubles of project classes, not of the outside world" do
      found = spec_offenses("Spec/StubsInternalCode", <<~RUBY)
        RSpec.describe Converter do
          it "a" do
            allow(Rate).to receive(:current).and_return(2)
            rate = instance_double(Rate)
            allow(Time).to receive(:now)
            allow(Net::HTTP).to receive(:get)
          end
        end
      RUBY
      expect(lines_of(found)).to eq [3, 4]
    end

    it "resolves constants the way Ruby does from where they are written" do
      importer = <<~RUBY
        module Importers
          class Logger < ::Logger; end
          class Feed; end
        end
      RUBY
      found = offenses("Spec/StubsInternalCode", <<~RUBY, path: spec_path, others: app_code.merge("lib/importers.rb" => importer))
        RSpec.describe Converter do
          it { instance_spy(Logger) }
          it { allow(Importers::Logger).to receive(:new) }
        end
        module Importers
          RSpec.describe Feed do
            it { instance_double(Logger) }
            it { allow(::Logger).to receive(:new) }
          end
        end
      RUBY
      expect(lines_of(found)).to eq [3, 7]
    end

    it "honours allowed_receivers" do
      found = spec_offenses("Spec/StubsInternalCode", "allow(Rate).to receive(:current)",
                            options: { "allowed_receivers" => ["Rate"] })
      expect(found).to eq []
    end
  end

  describe "Spec/TestsMechanics" do
    it "flags expectations on private methods, ivar access, private send and call order" do
      found = spec_offenses("Spec/TestsMechanics", <<~RUBY)
        RSpec.describe Converter do
          it "a" do
            expect(subject).to receive(:rate)
            expect(subject.instance_variable_get(:@rate)).to eq 2
            expect(subject.send(:rate)).to eq 2
            expect(Rate).to receive(:current).ordered
          end
        end
      RUBY
      expect(lines_of(found)).to eq [3, 4, 5, 6]
    end

    it "flags a private method expected on an instance held in a let" do
      found = spec_offenses("Spec/TestsMechanics", <<~RUBY)
        RSpec.describe Converter do
          let(:converter) { described_class.new }
          it { expect(converter).to receive(:rate) }
        end
      RUBY
      expect(lines_of(found)).to eq [3]
    end

    it "leaves a collaborator alone when another class has a private method of that name" do
      found = spec_offenses("Spec/TestsMechanics", <<~RUBY, path: "spec/models/rate_spec.rb")
        RSpec.describe Rate do
          it "asks for the rate" do
            source = Object.new
            expect(source).to receive(:rate)
            expect(Net::HTTP).to receive(:rate)
            described_class.refresh(source)
          end
        end
      RUBY
      expect(found).to eq []
    end

    it "accepts expectations on public methods" do
      found = spec_offenses("Spec/TestsMechanics", <<~RUBY)
        RSpec.describe Converter do
          it { expect(subject).to receive(:convert) }
        end
      RUBY
      expect(found).to eq []
    end
  end
end
