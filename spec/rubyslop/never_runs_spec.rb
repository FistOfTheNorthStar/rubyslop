# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Spec/NeverRuns" do
  let(:examples) do
    <<~RUBY
      RSpec.describe Converter do
        it { expect(subject.convert(1)).to eq 2 }
      end
    RUBY
  end

  it "flags a file of examples under spec/ whose name RSpec does not load" do
    found = offenses("Spec/NeverRuns", examples, path: "spec/services/converter.rb")
    expect(found.map(&:message)).to eq ["RSpec only loads files named `*_spec.rb`, so the examples in this file never run"]
  end

  it "leaves alone spec files, support files and helpers without examples" do
    helper = "module Helpers; def describe_rate(rate) = rate.to_s; end"
    found = [
      offenses("Spec/NeverRuns", examples, path: "spec/services/converter_spec.rb"),
      offenses("Spec/NeverRuns", examples, path: "spec/support/converter_examples.rb"),
      offenses("Spec/NeverRuns", helper, path: "spec/services/helpers.rb")
    ]
    expect(found).to eq [[], [], []]
  end

  describe "shared groups" do
    let(:shared) do
      <<~RUBY
        RSpec.shared_examples "a converter" do
          it { expect(subject.convert(1)).to eq 2 }
        end
        shared_examples_for "a rate for EUR" do
          it { expect(subject.rate).to eq 2 }
        end
        shared_context "with rates", :rates do
          it { expect(Rate.count).to eq 1 }
        end
        shared_context "with a tenant" do
          before { Tenant.switch("a") }
        end
      RUBY
    end

    def shared_offenses(spec)
      offenses("Spec/NeverRuns", shared, path: "spec/support/shared.rb", others: { "spec/models/rate_spec.rb" => spec })
    end

    it "flags a shared group that nothing includes" do
      found = shared_offenses("RSpec.describe(Rate) { it_behaves_like \"a rate for \#{currency}\" }")
      expect(found.map { |offense| [offense.line, offense.message] }).to eq [
        [1, "Nothing includes the shared group \"a converter\", so its examples never run"]
      ]
    end

    it "leaves alone included groups, and every group when an include computes its name" do
      found = [
        shared_offenses("RSpec.describe(Rate) { it_behaves_like 'a converter'; include_examples 'a rate for EUR' }"),
        shared_offenses("RSpec.describe(Rate) { GROUPS.each { |group| it_behaves_like group } }")
      ]
      expect(found).to eq [[], []]
    end
  end
end
