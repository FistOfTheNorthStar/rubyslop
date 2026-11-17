# frozen_string_literal: true

module Rubyslop
  module Rules
    module SpecRule
      def applies_to?(file) = file.spec?

      private

      def each_example(file)
        AST.walk(file.ast) do |node, ancestors|
          yield node, ancestors.dup if RSpecDSL.example?(node) && !RSpecDSL.pending?(node)
        end
      end

      def message_list(setup) = setup.messages.map { |message| ".#{message}" }.join(", ")
    end

    class CannotFail < Rule
      include SpecRule

      meta id: "Spec/CannotFail", severity: :error, summary: "Example cannot fail"

      WEAK = {
        positive: %i[be_truthy be_present be_a be_an be_kind_of be_a_kind_of be_instance_of be_an_instance_of respond_to be],
        negative: %i[raise_error be_nil be_blank]
      }.freeze
      PREDICATE_CHECKS = %i[be_truthy be_present].freeze
      TYPE_CHECKS = %i[be_a be_an be_kind_of be_a_kind_of be_instance_of be_an_instance_of].freeze
      BROAD_TYPES = %w[Object BasicObject Hash Array String Integer Numeric Float Symbol Enumerable
                       ActiveRecord::Base ApplicationRecord ActiveRecord::Relation].freeze
      IDENTITY = %i[eq eql equal be match].freeze

      def check(file)
        offenses = []
        each_example(file) do |example, _|
          verdicts = verdicts_for(example)
          next if verdicts.any? { |kind, _| kind == :strong }

          offenses << offense(file, example, message(verdicts))
        end
        offenses
      end

      private

      def verdicts_for(example)
        verdicts = []
        consumed = Set.new
        AST.each_call(example.block) do |call|
          if AST.call_named?(call, *RSpecDSL::RUNNERS) && AST.bare_call?(call.receiver, *RSpecDSL::EXPECTATION_TARGETS)
            consumed << call.receiver.location.start_offset
            verdicts << classify(call)
          elsif expectation_call?(call) && !consumed.include?(call.location.start_offset)
            verdicts << [:strong, call.name]
          end
        end
        verdicts
      end

      def expectation_call?(call)
        call.receiver.nil? &&
          (RSpecDSL.builtin_expectation?(call) || call.name.start_with?("expect_") ||
           index.expectation_helpers.include?(call.name))
      end

      def classify(runner)
        matcher = AST.args(runner).first
        return [:strong, nil] unless matcher.is_a?(Prism::CallNode) && matcher.receiver.nil?

        negated = runner.name != :to
        expect_call = runner.receiver
        actual = expect_call.name == :expect ? AST.args(expect_call).first : nil
        expected = AST.args(matcher).first

        if !negated && IDENTITY.include?(matcher.name) && actual && expected && AST.source(actual) == AST.source(expected)
          return [:tautology, matcher.name]
        end

        weak_list = negated ? WEAK[:negative] : WEAK[:positive]
        return [:strong, matcher.name] unless weak_list.include?(matcher.name)
        return [:strong, matcher.name] if matcher.name == :be && expected
        return [:strong, matcher.name] if PREDICATE_CHECKS.include?(matcher.name) && predicate?(actual)
        if TYPE_CHECKS.include?(matcher.name) && !BROAD_TYPES.include?(AST.const_name(expected)&.delete_prefix("::"))
          return [:strong, matcher.name]
        end

        [:weak, "#{runner.name} #{matcher.name}"]
      end

      def predicate?(actual) = actual.is_a?(Prism::CallNode) && actual.name.end_with?("?")

      def message(verdicts)
        if verdicts.empty?
          "Example has no assertion; it passes as long as nothing raises"
        elsif verdicts.any? { |kind, _| kind == :tautology }
          "Example compares a value with itself"
        else
          weak = verdicts.map(&:last).uniq.map { |label| "`#{label}`" }.join(", ")
          "Example only asserts #{weak}, which passes for almost any result; assert the actual outcome"
        end
      end
    end

    class UnexplainedInvalid < Rule
      include SpecRule

      meta id: "Spec/UnexplainedInvalid", severity: :warning,
           summary: "Example ends by asserting a record is invalid without checking which error"

      FALSY = %i[be_falsey be_falsy].freeze
      ERROR_CHECKS = %i[errors full_messages of_kind? added? have_error have_errors_on have_error_on].freeze

      def check(file)
        offenses = []
        each_example(file) do |example, _|
          assertion = nil
          explained = false
          AST.each_call(example.block) do |call|
            explained ||= ERROR_CHECKS.include?(call.name)
            next unless AST.call_named?(call, *RSpecDSL::RUNNERS)

            assertion = invalid_assertion?(call) ? call : nil
          end
          next if assertion.nil? || explained

          offenses << offense(file, assertion,
                              "Asserts the record is invalid without checking which error, so it stays green when it " \
                              "fails for an unrelated reason (a factory missing a field). Assert `errors[:attribute]` " \
                              "or `errors.of_kind?(:attribute, :blank)`")
        end
        offenses
      end

      private

      def invalid_assertion?(call)
        return false unless AST.call_named?(call, *RSpecDSL::RUNNERS) && call.receiver.is_a?(Prism::CallNode)

        matcher = AST.args(call).first
        return false unless matcher.is_a?(Prism::CallNode) && matcher.receiver.nil?

        negated = call.name != :to
        return record_invalid_error?(matcher) if !negated && call.receiver.block

        actual = AST.args(call.receiver).first
        validity_call = AST.call_named?(actual, :valid?, :save)
        if negated
          matcher.name == :be_valid || (validity_call && matcher.name == :be_truthy)
        else
          matcher.name == :be_invalid || (validity_call && falsy_matcher?(matcher))
        end
      end

      def falsy_matcher?(matcher)
        return true if FALSY.include?(matcher.name)

        %i[be eq eql equal].include?(matcher.name) && AST.args(matcher).first.is_a?(Prism::FalseNode)
      end

      def record_invalid_error?(matcher)
        matcher.name == :raise_error && AST.args(matcher).size == 1 && matcher.block.nil? &&
          AST.const_name(AST.args(matcher).first)&.end_with?("RecordInvalid")
      end
    end

    class AssertsStubbedValue < Rule
      include SpecRule

      meta id: "Spec/AssertsStubbedValue", severity: :error,
           summary: "Example asserts a value it stubbed itself"

      def check(file)
        offenses = []
        each_example(file) do |example, ancestors|
          stubs = stubs_for(example, ancestors)
          next if stubs.empty?

          AST.each_call(example.block) do |call|
            found = asserted_stub(call, stubs) || invoked_mock(call, stubs)
            offenses << found_offense(file, call, *found) if found
          end
        end
        offenses
      end

      private

      def stubs_for(example, ancestors)
        hooks = RSpecDSL.enclosing_groups(ancestors).flat_map { |group| RSpecDSL.hooks_of(group) }
        [example, *hooks].flat_map { |node| collect_stubs(node.block) }
                         .reject(&:spy_assertion?).select(&:target)
      end

      def collect_stubs(node)
        stubs = []
        AST.walk(node) { |child, _| (setup = RSpecDSL.mock_setup(child)) && stubs << setup }
        stubs
      end

      def asserted_stub(call, stubs)
        return unless AST.call_named?(call, *RSpecDSL::RUNNERS) && AST.bare_call?(call.receiver, :expect)

        actual = AST.args(call.receiver).first
        stub = matching_stub(actual, stubs) or return
        [:asserted, actual, stub]
      end

      def invoked_mock(call, stubs)
        stub = matching_stub(call, stubs.select { |setup| setup.kind == :expect }) or return
        [:invoked, call, stub]
      end

      def matching_stub(call, stubs)
        return unless call.is_a?(Prism::CallNode) && call.receiver

        receiver = AST.source(call.receiver)
        stubs.find { |setup| setup.messages.include?(call.name) && AST.source(setup.target) == receiver }
      end

      def found_offense(file, call, kind, actual, stub)
        line = stub.node.location.start_line
        message = if kind == :asserted
                    "Asserts `#{AST.source(actual)}`, which this spec stubbed on line #{line}: it tests the stub, not the code"
                  else
                    "Calls `#{AST.source(actual)}` directly after mocking it on line #{line}: the mock satisfies itself"
                  end
        offense(file, call, message)
      end
    end

    class StubsObjectUnderTest < Rule
      include SpecRule

      meta id: "Spec/StubsObjectUnderTest", severity: :error,
           summary: "Stubs the object under test"

      def check(file)
        subjects = RSpecDSL.named_subjects(file.ast)
        offenses = []
        AST.walk(file.ast) do |node, ancestors|
          setup = RSpecDSL.mock_setup(node) or next
          next if setup.spy_assertion?

          label = subject_label(setup, RSpecDSL.described_class(ancestors), subjects) or next
          offenses << offense(file, node, "Stubs #{label} (#{message_list(setup)}): the example then exercises the stub, not the code")
        end
        offenses
      end

      private

      def subject_label(setup, described, subjects)
        target = setup.target
        any_instance = setup.kind.to_s.end_with?("any_instance_of")
        if target.is_a?(Prism::CallNode) && target.receiver.nil? && target.arguments.nil? &&
           (target.name == :subject || subjects.include?(target.name))
          "the subject"
        elsif AST.bare_call?(target, :described_class) || (described && AST.const_name(target) == described)
          any_instance ? "every instance of the described class" : "the described class"
        elsif AST.call_named?(target, :new) &&
              (AST.bare_call?(target.receiver, :described_class) || (described && AST.const_name(target.receiver) == described))
          "an instance of the described class"
        end
      end
    end

    class StubsInternalCode < Rule
      include SpecRule

      meta id: "Spec/StubsInternalCode", severity: :warning,
           summary: "Stubs or doubles the project's own code"

      ADVICE = "use the real object and stub only what you don't own (HTTP via WebMock/VCR, time, randomness)"

      def check(file)
        allowed = options.fetch("allowed_receivers", [])
        offenses = []
        AST.walk(file.ast) do |node, ancestors|
          name, verb = stubbed_constant(node)
          next unless name
          next if allowed.include?(name) || name == RSpecDSL.described_class(ancestors)
          next unless index.project_constant?(name)

          offenses << offense(file, node, "#{verb.call(name)} from this project; #{ADVICE}")
        end
        offenses
      end

      private

      def stubbed_constant(node)
        if (setup = RSpecDSL.mock_setup(node))
          return if setup.spy_assertion?

          name = target_constant(setup.target)
          [name, ->(n) { "Stubs #{n}#{message_list(setup)}" }] if name
        elsif AST.bare_call?(node, *RSpecDSL::DOUBLES)
          argument = AST.args(node).first
          name = AST.const_name(argument) || (argument.is_a?(Prism::StringNode) ? argument.unescaped : nil)
          [name, ->(n) { "Replaces #{n} with `#{node.name}`" }] if name
        end
      end

      def target_constant(target)
        case target
        when Prism::ConstantReadNode, Prism::ConstantPathNode then AST.const_name(target)
        when Prism::CallNode then AST.const_name(target.receiver) if target.name == :new
        end
      end
    end

    class TestsMechanics < Rule
      include SpecRule

      meta id: "Spec/TestsMechanics", severity: :warning,
           summary: "Asserts implementation details instead of behaviour"

      def check(file)
        offenses = []
        AST.walk(file.ast) do |node, ancestors|
          next unless node.is_a?(Prism::CallNode)

          message = mechanics_message(node, RSpecDSL.described_class(ancestors))
          offenses << offense(file, node, message) if message
        end
        offenses
      end

      private

      def mechanics_message(node, described)
        if (setup = RSpecDSL.mock_setup(node))
          mock_message(node, setup, described)
        elsif AST.bare_call?(node, :assigns)
          "Asserts controller instance variables via `assigns`; assert the response instead"
        elsif %i[instance_variable_get instance_variable_set].include?(node.name)
          "Reaches into instance variables with `#{node.name}`; test through the public interface"
        elsif %i[send __send__].include?(node.name) && node.receiver
          method = AST.symbol_value(AST.args(node).first)
          "Calls private `#{method}` via `#{node.name}`; test it through the public method that uses it" if
            method && index.private_method?(described, method)
        end
      end

      def mock_message(node, setup, described)
        return unless setup.kind.to_s.start_with?("expect")

        owner = AST.const_name(setup.target) || described
        private_messages = setup.messages.select { |message| index.private_method?(owner, message) }
        if private_messages.any?
          "Expects a call to private #{private_messages.map { |m| "`#{m}`" }.join(', ')}; assert the outcome instead"
        elsif RSpecDSL.matcher_chain(AST.args(node).first).any? { |call| call.name == :ordered }
          "Asserts call order with `.ordered`; assert the resulting state instead"
        end
      end
    end
  end
end
