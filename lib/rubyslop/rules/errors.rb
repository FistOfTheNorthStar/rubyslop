# frozen_string_literal: true

module Rubyslop
  module Rules
    class SwallowedException < Rule
      meta id: "Errors/SwallowedException", severity: :error,
           summary: "Rescues everything and only logs or returns a blank value; the failure disappears"

      BROAD = %w[StandardError Exception RuntimeError].freeze
      LOG_METHODS = %i[debug info warn error fatal unknown].freeze
      PRINT_METHODS = %i[puts warn p pp print].freeze
      ACKNOWLEDGED = %r{rubocop:disable\s+.*(Style/RescueModifier|Style/RescueStandardError|Lint/SuppressedException|Lint/RescueException)}
      CONDITIONALS = [Prism::IfNode, Prism::UnlessNode, Prism::WhileNode, Prism::UntilNode].freeze
      TRANSPARENT = [Prism::ParenthesesNode, Prism::StatementsNode, Prism::LocalVariableWriteNode].freeze
      COMPARISONS = %i[== != !].freeze
      REPORTERS = %i[capture_exception capture_message notify].freeze

      def applies_to?(file) = !file.test_code?

      def check(file)
        offenses = []
        AST.walk(file.ast) do |node, ancestors|
          next if inside_handled_failure?(node, ancestors)

          case node
          when Prism::RescueNode
            next if acknowledged?(file, node.location.start_line)

            offenses << offense(file, node, message_for(node)) if broad?(node) && silent_body?(node.statements)
          when Prism::RescueModifierNode
            next if tested?(node, ancestors)

            if silent?(node.rescue_expression) && !acknowledged?(file, node.keyword_loc.start_line)
              offenses << offense(file, node.keyword_loc,
                                  "`rescue #{AST.source(node.rescue_expression)}` modifier hides every StandardError")
            end
          end
        end
        offenses
      end

      private

      def acknowledged?(file, line)
        file.comments.any? do |comment|
          [line, line - 1].include?(comment.location.start_line) && comment.slice.match?(ACKNOWLEDGED)
        end
      end

      def tested?(node, ancestors)
        parent = ancestors.reverse.find { |ancestor| !TRANSPARENT.any? { |type| ancestor.is_a?(type) } }
        case parent
        when *CONDITIONALS then within?(node, parent.predicate)
        when Prism::CallNode then COMPARISONS.include?(parent.name)
        else false
        end
      end

      # why: Cleanup inside a handler that already reports, retries or re-raises can't hide the failure.
      def inside_handled_failure?(node, ancestors)
        ancestors.grep(Prism::RescueNode).any? do |handler|
          next false unless within?(node, handler.statements)

          found = false
          AST.walk(handler.statements) { |inner, _| found ||= reports?(inner) }
          found
        end
      end

      def within?(node, container)
        !container.nil? && container.location.start_offset <= node.location.start_offset &&
          node.location.end_offset <= container.location.end_offset
      end

      def reports?(node)
        node.is_a?(Prism::RetryNode) ||
          (node.is_a?(Prism::CallNode) && (AST.bare_call?(node, :raise) || REPORTERS.include?(node.name)))
      end

      def message_for(node)
        caught = node.exceptions.empty? ? "StandardError" : node.exceptions.map(&:slice).join(", ")
        "Rescues #{caught} and only logs or returns a blank value: callers can't tell failure from empty. " \
          "Rescue the specific error you handle, or re-raise"
      end

      def broad?(node)
        node.exceptions.empty? ||
          node.exceptions.any? { |exception| BROAD.include?(AST.const_name(exception)&.delete_prefix("::")) }
      end

      def silent_body?(statements)
        AST.statements(statements).all? { |statement| silent?(statement) }
      end

      def silent?(node)
        case node
        when Prism::NilNode, Prism::FalseNode, Prism::TrueNode, Prism::SymbolNode, Prism::IntegerNode
          true
        when Prism::StringNode
          node.unescaped.empty?
        when Prism::ArrayNode, Prism::HashNode
          node.elements.empty?
        when Prism::ReturnNode, Prism::NextNode, Prism::BreakNode
          AST.args(node).all? { |arg| silent?(arg) }
        when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode
          silent?(node.value)
        when Prism::CallNode
          logging?(node)
        else
          false
        end
      end

      def logging?(call)
        return true if call.receiver.nil? && PRINT_METHODS.include?(call.name)

        LOG_METHODS.include?(call.name) && call.receiver && AST.source(call.receiver).match?(/logger\z/i)
      end
    end
  end
end
