# frozen_string_literal: true

module Rubyslop
  module RSpecDSL
    GROUPS = %i[describe context feature example_group shared_examples shared_examples_for shared_context].freeze
    EXAMPLES = %i[it specify example scenario its].freeze
    HOOKS = %i[before prepend_before append_before].freeze
    TEARDOWN_HOOKS = %i[after prepend_after append_after around].freeze
    LETS = %i[let let! subject subject!].freeze
    EXPECTATION_TARGETS = %i[expect is_expected are_expected expect_any_instance_of].freeze
    BUILTIN_EXPECTATIONS = %i[expect is_expected are_expected expect_any_instance_of should should_not].freeze
    RECEIVER_EXPECTATIONS = %i[should should_not should_receive should_not_receive expects].freeze
    PASS_THROUGH = %i[and_call_original and_wrap_original].freeze
    RUNNERS = %i[to not_to to_not].freeze
    MOCK_TARGETS = %i[allow expect allow_any_instance_of expect_any_instance_of].freeze
    RECEIVE_MATCHERS = %i[receive receive_messages receive_message_chain have_received].freeze
    DOUBLES = %i[instance_double class_double object_double instance_spy class_spy].freeze

    MockSetup = Data.define(:kind, :target, :matcher, :messages, :returns, :node) do
      def spy_assertion? = matcher == :have_received
    end

    module_function

    def group?(node)
      AST.call_named?(node, *GROUPS) && node.block &&
        (node.receiver.nil? || AST.const_name(node.receiver) == "RSpec")
    end

    def example?(node)
      AST.call_named?(node, *EXAMPLES) && node.receiver.nil? && node.block.is_a?(Prism::BlockNode)
    end

    def pending?(example)
      found = false
      AST.each_call(example.block) { |call| found ||= AST.bare_call?(call, :skip, :pending) }
      found
    end

    def builtin_expectation?(call)
      call.receiver.nil? &&
        (BUILTIN_EXPECTATIONS.include?(call.name) || call.name.start_with?("assert", "refute"))
    end

    def receiver_expectation?(call) = !call.receiver.nil? && RECEIVER_EXPECTATIONS.include?(call.name)

    def passes_through?(runner)
      matcher_chain(AST.args(runner).first).any? { |call| PASS_THROUGH.include?(call.name) }
    end

    def described_class(ancestors)
      ancestors.reverse_each do |node|
        next unless group?(node)

        name = AST.const_name(AST.args(node).first)
        return name if name
      end
      nil
    end

    def enclosing_groups(ancestors)
      ancestors.select { |node| group?(node) }
    end

    def hooks_of(group, kinds = HOOKS)
      AST.block_body(group).select { |node| AST.bare_call?(node, *kinds) && node.block }
    end

    def let?(node) = AST.bare_call?(node, *LETS) && node.block.is_a?(Prism::BlockNode)

    def lets_of(group)
      AST.block_body(group).select { |node| let?(node) }
    end

    def mock_setup(node)
      return unless AST.call_named?(node, *RUNNERS)

      target_call = node.receiver
      return unless AST.bare_call?(target_call, *MOCK_TARGETS)

      matcher_chain = matcher_chain(AST.args(node).first)
      root = matcher_chain.last
      return unless AST.bare_call?(root, *RECEIVE_MATCHERS)

      messages, returns = stubbed_messages(root)
      matcher_chain.each { |call| returns.concat(AST.args(call)) if call.name == :and_return }
      MockSetup.new(kind: target_call.name, target: AST.args(target_call).first, matcher: root.name,
                    messages:, returns:, node:)
    end

    def matcher_chain(matcher)
      chain = []
      current = matcher
      while current.is_a?(Prism::CallNode)
        chain << current
        break if current.receiver.nil?

        current = current.receiver
      end
      chain
    end

    def stubbed_messages(receive_call)
      first = AST.args(receive_call).first
      if receive_call.name == :receive_messages || first.is_a?(Prism::KeywordHashNode) || first.is_a?(Prism::HashNode)
        pairs = first.respond_to?(:elements) ? first.elements.grep(Prism::AssocNode) : []
        [pairs.filter_map { |pair| AST.symbol_value(pair.key) }, pairs.map(&:value)]
      else
        [[AST.symbol_value(first)].compact, []]
      end
    end

    def named_subjects(ast)
      names = Set.new
      AST.each_call(ast) do |call|
        next unless AST.bare_call?(call, :subject, :subject!)

        name = AST.symbol_value(AST.args(call).first)
        names << name if name
      end
      names
    end
  end
end
