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

      def expectation_call?(call)
        return RSpecDSL.receiver_expectation?(call) unless call.receiver.nil?

        RSpecDSL.builtin_expectation?(call) || call.name.start_with?("expect_") ||
          index.expectation_helpers.include?(call.name)
      end

      def target_kind(node, described, subjects)
        if node.is_a?(Prism::CallNode) && node.receiver.nil? && node.arguments.nil? &&
           (node.name == :subject || subjects.include?(node.name))
          :subject
        elsif AST.bare_call?(node, :described_class) || (described && AST.const_name(node) == described)
          :described
        elsif AST.call_named?(node, :new) && target_kind(node.receiver, described, subjects) == :described
          :instance
        end
      end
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
      RAISE = %i[raise_error raise_exception].freeze
      ANY_ERROR = %w[StandardError Exception].freeze
      SIZES = %i[size count length].freeze
      LITERALS = [Prism::IntegerNode, Prism::FloatNode, Prism::StringNode, Prism::SymbolNode, Prism::TrueNode,
                  Prism::FalseNode, Prism::NilNode].freeze
      DANGLING = "`expect(...)` without `.to`: nothing is asserted"

      def check(file)
        offenses = []
        each_example(file) do |example, ancestors|
          verdicts = verdicts_for(example)
          dangling = verdicts.select { |kind, _| kind == :dangling }
          dangling.each { |_, node| offenses << offense(file, node, DANGLING) }
          next if dangling.any? || strong?(verdicts) || hook_asserts?(ancestors)

          offenses << offense(file, example, message(verdicts))
        end
        offenses
      end

      private

      def strong?(verdicts) = verdicts.any? { |kind, _| kind == :strong }

      def hook_asserts?(ancestors)
        kinds = RSpecDSL::HOOKS + RSpecDSL::TEARDOWN_HOOKS
        RSpecDSL.enclosing_groups(ancestors).any? do |group|
          RSpecDSL.hooks_of(group, kinds).any? { |hook| strong?(verdicts_for(hook)) }
        end
      end

      def verdicts_for(example)
        verdicts = []
        consumed = Set.new
        AST.each_call(example.block) do |call|
          if AST.bare_call?(call.receiver, *RSpecDSL::EXPECTATION_TARGETS)
            consumed << call.receiver.location.start_offset
            verdicts << (RSpecDSL::RUNNERS.include?(call.name) ? classify(call) : [:strong, call.name])
          elsif expectation_call?(call) && !consumed.include?(call.location.start_offset)
            verdicts << (AST.bare_call?(call, *RSpecDSL::EXPECTATION_TARGETS) ? [:dangling, call] : [:strong, call.name])
          end
        end
        verdicts
      end

      def classify(runner)
        matcher = AST.args(runner).first
        negated = runner.name != :to
        expect_call = runner.receiver
        actual = expect_call.name == :expect ? AST.args(expect_call).first : nil
        return [:weak, "to be >= 0"] if !negated && never_negative?(actual, matcher)
        return [:strong, nil] unless matcher.is_a?(Prism::CallNode) && matcher.receiver.nil?

        expected = AST.args(matcher).first

        if !negated && IDENTITY.include?(matcher.name) && actual && expected && AST.source(actual) == AST.source(expected)
          return [:tautology, matcher.name]
        end
        return [:literal, AST.source(actual)] if literal?(actual) && AST.args(matcher).all? { |argument| literal?(argument) }
        return [:any_error, matcher.name] if !negated && any_error?(matcher)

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

      def literal?(node) = LITERALS.any? { |type| node.is_a?(type) }

      def any_error?(matcher)
        return false unless RAISE.include?(matcher.name) && matcher.block.nil?

        arguments = AST.args(matcher)
        arguments.empty? || (arguments.size == 1 && ANY_ERROR.include?(AST.const_name(arguments.first)))
      end

      def never_negative?(actual, matcher)
        AST.call_named?(actual, *SIZES) && AST.call_named?(matcher, :>=) && AST.bare_call?(matcher.receiver, :be) &&
          (zero = AST.args(matcher).first).is_a?(Prism::IntegerNode) && zero.value.zero?
      end

      def message(verdicts)
        if verdicts.empty?
          "Example has no assertion; it passes as long as nothing raises"
        elsif verdicts.any? { |kind, _| kind == :tautology }
          "Example compares a value with itself"
        elsif (literal = verdicts.find { |kind, _| kind == :literal })
          "Example asserts on the literal `#{literal.last}`, not on anything the code produced"
        elsif verdicts.any? { |kind, _| kind == :any_error }
          "Example only asserts that some error is raised, which a typo's NoMethodError satisfies; name the error class"
        else
          weak = verdicts.map(&:last).uniq.map { |label| "`#{label}`" }.join(", ")
          "Example only asserts #{weak}, which passes for almost any result; assert the actual outcome"
        end
      end
    end

    class AssertionMayNotRun < Rule
      include SpecRule

      meta id: "Spec/AssertionMayNotRun", severity: :warning,
           summary: "Every assertion in the example sits where it may never run"

      LOOPS = %i[each each_with_index each_with_object each_pair each_key each_value each_slice each_cons each_entry
                 find_each map flat_map times].freeze
      KEEPS_SIZE = %i[keys values each each_with_index with_index map to_a entries sort sort_by reverse zip freeze dup
                      each_slice each_cons product times].freeze
      FILLED = %i[create_list build_list build_stubbed_list create_pair build_pair].freeze
      FAILS = %i[fail raise flunk].freeze
      STUBS = %i[allow allow_any_instance_of].freeze
      EXITS = [Prism::NextNode, Prism::ReturnNode, Prism::BreakNode].freeze
      APPENDS = %i[<< push append concat unshift].freeze
      SWALLOWING = %w[Exception ExpectationNotMetError].freeze
      Scope = Data.define(:locals, :lets, :appended)
      MESSAGES = {
        rescue: "Every assertion is inside `rescue`, so the example passes when nothing is raised; " \
                "use `expect { ... }.to raise_error(Class) { |error| ... }`",
        loop: "Every assertion is inside a loop over `%s`, so the example passes when that is empty; assert its size too",
        conditional: "Every assertion depends on `%s`, so the example passes when that does not hold",
        stub: "Every assertion is inside a stub's block, which only runs if the stub is called; assert the call as well",
        swallowed: "Every assertion is inside a `begin` whose `rescue` also catches the failed expectation"
      }.freeze

      def check(file)
        appended = appended_in(file)
        offenses = []
        each_example(file) do |example, ancestors|
          scope = Scope.new(locals: locals_of(example), lets: lets_for(ancestors), appended:)
          guards = guards_of(example, scope)
          next if guards.empty? || guards.any?(&:nil?)

          node, kind, subject = guards.first
          offenses << offense(file, node, format(MESSAGES.fetch(kind), subject&.then { |text| shorten(text) }))
        end
        offenses
      end

      private

      def shorten(text) = text.size > 60 ? "#{text[0, 57]}..." : text

      def lets_for(ancestors)
        RSpecDSL.enclosing_groups(ancestors).flat_map { |group| RSpecDSL.lets_of(group) }.each_with_object({}) do |let, lets|
          name = AST.symbol_value(AST.args(let).first)
          lets[name] = AST.block_body(let).last if name
        end
      end

      def appended_in(file)
        names = Set.new
        AST.each_call(file.ast) do |call|
          next unless APPENDS.include?(call.name)

          receiver = call.receiver
          bare = receiver.is_a?(Prism::CallNode) && receiver.receiver.nil?
          names << receiver.name if receiver.is_a?(Prism::LocalVariableReadNode) || bare
        end
        names
      end

      def guards_of(example, scope)
        exit_guard = early_exit(example)
        guards = []
        AST.walk(example.block) do |node, ancestors|
          next unless node.is_a?(Prism::CallNode) && expectation_call?(node)

          guard = guard_for([*ancestors, node], scope)
          guard ||= exit_guard if exit_guard && exit_guard.first.location.start_offset < node.location.start_offset
          guards << guard
        end
        guards
      end

      def locals_of(example)
        locals = {}
        AST.walk(example.block) { |node, _| locals[node.name] = node.value if node.is_a?(Prism::LocalVariableWriteNode) }
        locals
      end

      def early_exit(example)
        AST.block_body(example).each do |statement|
          next unless statement.is_a?(Prism::IfNode) || statement.is_a?(Prism::UnlessNode)

          body = AST.statements(statement.statements)
          return [statement, :conditional, AST.source(statement.predicate)] if body.size == 1 && EXITS.include?(body.first.class)
        end
        nil
      end

      def guard_for(path, scope)
        path.each_cons(2) do |parent, child|
          guard = guard_at(parent, child, path, scope)
          return guard if guard
        end
        nil
      end

      def guard_at(parent, child, path, scope)
        case parent
        when Prism::BeginNode
          [parent, :swallowed, nil] if child.equal?(parent.statements) && swallows?(parent.rescue_clause)
        when Prism::RescueNode
          [parent, :rescue, nil] if child.equal?(parent.statements) && !fails_first?(path, parent)
        when Prism::IfNode, Prism::UnlessNode
          [parent, :conditional, AST.source(parent.predicate)] unless child.equal?(parent.predicate) || exhaustive?(parent)
        when Prism::AndNode, Prism::OrNode
          [parent, :conditional, AST.source(parent.left)] if child.equal?(parent.right)
        when Prism::CallNode
          call_guard(parent, child, scope)
        end
      end

      def call_guard(call, child, scope)
        if child.equal?(call.block) && LOOPS.include?(call.name) && call.receiver && !filled?(call.receiver, scope)
          [call, :loop, AST.source(call.receiver)]
        elsif stub_block?(call, child)
          [call, :stub, nil]
        end
      end

      def stub_block?(call, child)
        return false if child.equal?(call.receiver)
        return true if RSpecDSL::RUNNERS.include?(call.name) && AST.bare_call?(call.receiver, *STUBS)

        child.equal?(call.block) && AST.bare_call?(RSpecDSL.matcher_chain(call).last, :stub_request)
      end

      def swallows?(clause)
        return false if clause.nil?

        catches = clause.exceptions.any? { |error| SWALLOWING.include?(AST.const_name(error)&.split("::")&.last) }
        reraises = false
        AST.each_call(clause.statements) { |call| reraises ||= AST.bare_call?(call, :raise) }
        (catches && !reraises) || swallows?(clause.subsequent)
      end

      def fails_first?(path, rescue_node)
        begin_node = path.take_while { |node| !node.equal?(rescue_node) }.reverse.find { |node| node.is_a?(Prism::BeginNode) }
        found = false
        AST.each_call(begin_node&.statements) { |call| found ||= AST.bare_call?(call, *FAILS) }
        found
      end

      def exhaustive?(node)
        return false unless asserts?(node.statements)

        other = node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause
        case other
        when Prism::ElseNode then asserts?(other.statements)
        when Prism::IfNode then exhaustive?(other)
        else false
        end
      end

      def asserts?(node)
        found = false
        AST.each_call(node) { |call| found ||= expectation_call?(call) }
        found
      end

      def filled?(node, scope, depth = 0)
        return false if depth > 5

        case node
        when Prism::ArrayNode, Prism::HashNode then node.elements.any?
        when Prism::RangeNode, Prism::IntegerNode, Prism::ConstantReadNode, Prism::ConstantPathNode then true
        when Prism::ParenthesesNode then filled?(AST.statements(node.body).last, scope, depth + 1)
        when Prism::LocalVariableReadNode
          scope.appended.include?(node.name) || filled?(scope.locals[node.name], scope, depth + 1)
        when Prism::CallNode then filled_call?(node, scope, depth)
        else false
        end
      end

      def filled_call?(call, scope, depth)
        if call.receiver.nil?
          return true if FILLED.include?(call.name)

          call.arguments.nil? && (scope.appended.include?(call.name) || filled?(scope.lets[call.name], scope, depth + 1))
        elsif call.name == :new && AST.const_name(call.receiver) == "Array"
          (size = AST.args(call).first).is_a?(Prism::IntegerNode) && size.value.positive?
        else
          KEEPS_SIZE.include?(call.name) && filled?(call.receiver, scope, depth + 1)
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
        each_example(file) do |example, ancestors|
          next if own_validity?(RSpecDSL.described_class(ancestors))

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

      # why: A plain class with its own `valid?` has no `errors` to check, so the advice can't be followed.
      def own_validity?(described)
        !described.nil? && index.method_lookup(index.resolve(described), :valid?) == :found
      end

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

      Stub = Data.define(:receiver, :messages, :kind, :line)

      def stubs_for(example, ancestors)
        groups = RSpecDSL.enclosing_groups(ancestors)
        lets = groups.flat_map { |group| RSpecDSL.lets_of(group) }
        scopes = [example, *groups.flat_map { |group| RSpecDSL.hooks_of(group) }]
        (scopes + lets).flat_map { |node| mock_stubs(node.block) } + let_doubles(lets) +
          scopes.flat_map { |node| local_doubles(node.block) }
      end

      def mock_stubs(node)
        stubs = []
        AST.walk(node) do |child, _|
          setup = RSpecDSL.mock_setup(child) or next
          next if setup.spy_assertion? || setup.target.nil? || RSpecDSL.passes_through?(child)

          stubs << Stub.new(receiver: AST.source(setup.target), messages: setup.messages, kind: setup.kind,
                            line: child.location.start_line)
        end
        stubs
      end

      def let_doubles(lets)
        lets.each_with_object({}) do |let, doubles|
          name = AST.symbol_value(AST.args(let).first) or next
          stub = double_stub(name, AST.block_body(let).last)
          stub ? doubles[name] = stub : doubles.delete(name)
        end.values
      end

      def local_doubles(node)
        stubs = []
        AST.walk(node) do |child, _|
          stub = child.is_a?(Prism::LocalVariableWriteNode) && double_stub(child.name, child.value)
          stubs << stub if stub
        end
        stubs
      end

      def double_stub(name, value)
        return unless AST.bare_call?(value, *RSpecDSL::DOUBLES, :double, :spy)

        messages = AST.keyword_args(value).filter_map { |pair| AST.symbol_value(pair.key) }
        Stub.new(receiver: name.to_s, messages:, kind: :double, line: value.location.start_line) if messages.any?
      end

      def asserted_stub(call, stubs)
        return unless AST.call_named?(call, *RSpecDSL::RUNNERS) && AST.bare_call?(call.receiver, :expect)

        actual = AST.args(call.receiver).first
        stub = matching_stub(actual, stubs) or return
        [stub.kind == :double ? :double : :asserted, actual, stub]
      end

      def invoked_mock(call, stubs)
        stub = matching_stub(call, stubs.select { |setup| setup.kind == :expect }) or return
        [:invoked, call, stub]
      end

      def matching_stub(call, stubs)
        return unless call.is_a?(Prism::CallNode) && call.receiver

        receiver = AST.source(call.receiver)
        stubs.find { |stub| stub.messages.include?(call.name) && stub.receiver == receiver }
      end

      def found_offense(file, call, kind, actual, stub)
        source = AST.source(actual)
        message = case kind
                  when :asserted then "Asserts `#{source}`, which this spec stubbed on line #{stub.line}: it tests the stub, not the code"
                  when :double then "Asserts `#{source}`, a value this spec gave the double on line #{stub.line}: it tests the double, not the code"
                  else "Calls `#{source}` directly after mocking it on line #{stub.line}: the mock satisfies itself"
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
          next if setup.spy_assertion? || node.name != :to || RSpecDSL.passes_through?(node)

          described = RSpecDSL.described_class(ancestors)
          label = subject_label(setup, described, subjects) or next
          scopes = scopes_for(ancestors) || [file.ast]
          next unless scopes.any? { |scope| invoked_on_target?(scope, setup, target_kind(setup.target, described, subjects), described, subjects) }

          offenses << offense(file, node, "Stubs #{label} (#{message_list(setup)}) and then calls it: the example " \
                                          "exercises the stub, not the code")
        end
        offenses
      end

      private

      def scopes_for(ancestors)
        groups = RSpecDSL.enclosing_groups(ancestors)
        example = ancestors.reverse.find { |node| RSpecDSL.example?(node) }
        return groups.last && [groups.last] unless example

        used = Set.new
        AST.each_call(example) { |call| used << call.name if call.receiver.nil? }
        used << :subject if used.include?(:is_expected)
        [example, *groups.flat_map { |group| RSpecDSL.lets_of(group) }.select { |let| used.include?(let_name(let)) }]
      end

      def let_name(let)
        AST.symbol_value(AST.args(let).first) || (let.name.to_s.start_with?("subject") ? :subject : nil)
      end

      # why: Stubbing a sibling method (I/O, config, a collaborator call) while the method under test runs for real
      # is ordinary isolation; only calling the stubbed method itself makes the example test the stub.
      def invoked_on_target?(scope, setup, target_kind, described, subjects)
        return true if setup.messages.empty?

        any_instance = setup.kind.to_s.end_with?("any_instance_of")
        AST.walk(scope) do |node, _|
          next unless node.is_a?(Prism::CallNode) && setup.messages.include?(node.name)

          receiver_kind = target_kind(node.receiver, described, subjects)
          return true if receiver_kind == target_kind && !any_instance
          return true if any_instance && %i[subject instance].include?(receiver_kind)
        end
        false
      end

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
          name, verb, constant = stubbed_constant(node)
          next unless name
          next if allowed.include?(name) || name == RSpecDSL.described_class(ancestors)
          next unless index.project_constant?(name, AST.top_level?(constant) ? [] : AST.nesting(ancestors))

          offenses << offense(file, node, "#{verb.call(name)} from this project; #{ADVICE}")
        end
        offenses
      end

      private

      def stubbed_constant(node)
        if (setup = RSpecDSL.mock_setup(node))
          return if setup.spy_assertion?

          constant = target_constant(setup.target)
          name = AST.const_name(constant)
          [name, ->(n) { "Stubs #{n}#{message_list(setup)}" }, constant] if name
        elsif AST.bare_call?(node, *RSpecDSL::DOUBLES)
          argument = AST.args(node).first
          name = AST.const_name(argument) || (argument.is_a?(Prism::StringNode) ? argument.unescaped : nil)
          [name, ->(n) { "Replaces #{n} with `#{node.name}`" }, argument] if name
        end
      end

      def target_constant(target)
        case target
        when Prism::ConstantReadNode, Prism::ConstantPathNode then target
        when Prism::CallNode then target.receiver if target.name == :new
        end
      end
    end

    class TestsMechanics < Rule
      include SpecRule

      meta id: "Spec/TestsMechanics", severity: :warning,
           summary: "Asserts implementation details instead of behaviour"

      def check(file)
        @subjects = RSpecDSL.named_subjects(file.ast)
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

        private_messages = setup.messages.select { |message| private_message?(setup.target, message, described) }
        if private_messages.any?
          "Expects a call to private #{private_messages.map { |m| "`#{m}`" }.join(', ')}; assert the outcome instead"
        elsif RSpecDSL.matcher_chain(AST.args(node).first).any? { |call| call.name == :ordered }
          "Asserts call order with `.ordered`; assert the resulting state instead"
        end
      end

      # why: A method with the same name being private somewhere in the project says nothing about a collaborator,
      # so that guess is kept for the object under test, whose method may live in a superclass or concern.
      def private_message?(target, message, described)
        constant = AST.const_name(target)
        return index.private_method?(constant, message, anywhere: false) if constant

        index.private_method?(described, message, anywhere: !target_kind(target, described, @subjects).nil?)
      end
    end
  end
end
