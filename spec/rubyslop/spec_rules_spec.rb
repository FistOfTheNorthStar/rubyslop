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

  describe "Spec/AssertsStubbedValue" do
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
    it "flags stubs on the subject and the described class" do
      found = spec_offenses("Spec/StubsObjectUnderTest", <<~RUBY)
        RSpec.describe Converter do
          subject(:converter) { described_class.new }
          it "a" do
            allow(converter).to receive(:rate).and_return(3)
            allow(described_class).to receive(:new).and_return(converter)
            allow_any_instance_of(Converter).to receive(:rate)
          end
        end
      RUBY
      expect(found.map(&:message)).to eq [
        "Stubs the subject (.rate): the example then exercises the stub, not the code",
        "Stubs the described class (.new): the example then exercises the stub, not the code",
        "Stubs every instance of the described class (.rate): the example then exercises the stub, not the code"
      ]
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
