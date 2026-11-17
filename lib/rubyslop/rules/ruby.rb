# frozen_string_literal: true

module Rubyslop
  module Rules
    class PointlessSafeNavigation < Rule
      meta id: "Ruby/PointlessSafeNavigation", severity: :warning,
           summary: "Safe navigation on a value that cannot be nil"

      NEVER_NIL = %i[
        new to_s to_a to_h to_i to_f to_sym inspect map select reject filter_map flat_map compact
        where order includes joins all none strip downcase upcase squish split keys values count size length
      ].freeze
      CHAIN_LIMIT = 3

      def check(file)
        offenses = []
        AST.walk(file.ast) do |node, ancestors|
          next unless node.is_a?(Prism::CallNode) && node.safe_navigation?

          reason = never_nil_reason(node.receiver) || already_checked_reason(node, ancestors.last)
          offenses << offense(file, node.call_operator_loc, "Safe navigation on #{reason}") if reason
          offenses << chain_offense(file, node, ancestors.last) if paranoid_chain_head?(node, ancestors.last)
        end
        offenses.compact
      end

      private

      def never_nil_reason(receiver)
        case receiver
        when Prism::SelfNode then "self"
        when Prism::ConstantReadNode, Prism::ConstantPathNode then "a constant (#{receiver.slice})"
        when Prism::StringNode, Prism::InterpolatedStringNode, Prism::ArrayNode, Prism::HashNode,
             Prism::IntegerNode, Prism::SymbolNode then "a literal"
        when Prism::CallNode
          # IMPORTANT: A bare `order` is probably an association; `x.order(:id)` is the query method.
          explicit = receiver.receiver || receiver.arguments
          if explicit && !receiver.safe_navigation? && NEVER_NIL.include?(receiver.name)
            "the result of `#{receiver.name}`, which never returns nil"
          end
        end
      end

      def already_checked_reason(node, parent)
        return unless parent.is_a?(Prism::AndNode) && parent.right.equal?(node)

        checked = parent.left
        checked = checked.receiver if AST.call_named?(checked, :present?, :presence)
        "`#{node.receiver.slice}`, which the left side of `&&` already checked" if same?(checked, node.receiver)
      end

      def same?(left, right) = left && right && AST.source(left) == AST.source(right)

      def paranoid_chain_head?(node, parent)
        return false if parent.is_a?(Prism::CallNode) && parent.safe_navigation? && parent.receiver.equal?(node)

        chain_length(node) >= CHAIN_LIMIT
      end

      def chain_length(node)
        length = 0
        while node.is_a?(Prism::CallNode)
          length += 1 if node.safe_navigation?
          node = node.receiver
        end
        length
      end

      def chain_offense(file, node, _parent)
        offense(file, node, "#{chain_length(node)} `&.` in one chain: decide which of these can actually be nil")
      end
    end

    class BooleanComparison < Rule
      meta id: "Ruby/BooleanComparison", severity: :info,
           summary: "Predicate compared against a boolean literal"

      def check(file)
        offenses = []
        AST.each_call(file.ast) do |call|
          next unless %i[== != === equal?].include?(call.name)
          next unless call.receiver.is_a?(Prism::CallNode) && call.receiver.name.end_with?("?")

          literal = AST.args(call).first
          next unless literal.is_a?(Prism::TrueNode) || literal.is_a?(Prism::FalseNode)

          offenses << offense(file, call, "Comparison with `#{literal.slice}`: use the value (or `!value`) directly")
        end
        offenses
      end
    end
  end
end
