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
      QUERY_METHODS = %i[where order includes joins all none count].freeze
      CHAIN_LIMIT = 3

      def self.never_nil_call?(call)
        return false if call.safe_navigation? || !NEVER_NIL.include?(call.name)
        return call.name == :new || QUERY_METHODS.include?(call.name) if AST.const_name(call.receiver)

        !call.receiver.nil?
      end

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
        when Prism::ConstantReadNode, Prism::ConstantPathNode then "a constant (#{receiver.slice})" if class_like?(receiver)
        when Prism::StringNode, Prism::InterpolatedStringNode, Prism::ArrayNode, Prism::HashNode,
             Prism::IntegerNode, Prism::SymbolNode then "a literal"
        when Prism::CallNode
          "the result of `#{receiver.name}`, which never returns nil" if self.class.never_nil_call?(receiver)
        end
      end

      # why: REDIS = ENV["REDIS_URL"] && Client.new can hold nil; a CamelCase name is a class or module.
      def class_like?(constant)
        name = AST.const_name(constant)
        !name.split("::").last.match?(/\A[A-Z][A-Z0-9_]*\z/) || index.project_constant?(name)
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

    class ImpossibleGuard < Rule
      meta id: "Ruby/ImpossibleGuard", severity: :warning,
           summary: "Nil check on a value that was just assigned something that cannot be nil"

      RAISING = %i[find_by! first! last! take! sole find_sole_by create! find_or_create_by!].freeze
      RECORD_BUILDERS = %i[create find_or_create_by find_or_initialize_by].freeze
      LITERALS = [Prism::StringNode, Prism::InterpolatedStringNode, Prism::ArrayNode, Prism::HashNode,
                  Prism::IntegerNode, Prism::FloatNode, Prism::SymbolNode].freeze
      WRITES = [Prism::LocalVariableWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
                Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableTargetNode].freeze
      CONDITIONALS = [Prism::IfNode, Prism::UnlessNode, Prism::WhileNode, Prism::UntilNode].freeze
      NIL_PREDICATES = %i[nil? present? blank?].freeze
      EMPTINESS_PREDICATES = %i[present? blank?].freeze
      COLLECTION_CLASSES = %w[Array Hash Set String].freeze
      Source = Data.define(:reason, :never_blank)

      def check(file)
        offenses = []
        AST.walk(file.ast) do |node, _|
          offenses.concat(check_statements(file, node.body)) if node.is_a?(Prism::StatementsNode)
        end
        offenses.uniq { |found| [found.line, found.column] }
      end

      private

      def check_statements(file, statements)
        known = {}
        statements.flat_map do |statement|
          written = written_names(statement)
          known.reject! { |name, _| written.include?(name) }
          found = known.empty? ? [] : guards(statement, known).map { |node, text| offense(file, node, text) }
          if statement.is_a?(Prism::LocalVariableWriteNode) && (source = never_nil(statement.value))
            known[statement.name] = source
          end
          found
        end
      end

      def written_names(statement)
        names = Set.new
        AST.walk(statement) { |node, _| names << node.name if WRITES.any? { |type| node.is_a?(type) } }
        names
      end

      def never_nil(value)
        return Source.new("a literal", filled_literal?(value)) if LITERALS.any? { |type| value.is_a?(type) }
        return unless value.is_a?(Prism::CallNode) && !value.safe_navigation?

        name = value.name
        constant = AST.const_name(value.receiver)
        if raising_finder?(value) then Source.new("`#{name}`, which raises instead of returning nil", true)
        elsif RECORD_BUILDERS.include?(name) && constant
          Source.new("`#{constant}.#{name}`, which always returns a record", true)
        elsif PointlessSafeNavigation.never_nil_call?(value)
          Source.new("`#{name}`, which never returns nil", name == :new && !COLLECTION_CLASSES.include?(constant))
        end
      end

      def filled_literal?(node)
        case node
        when Prism::StringNode then node.unescaped.scrub.match?(/\S/)
        when Prism::ArrayNode then node.elements.any?
        when Prism::HashNode then node.elements.any?
        else !node.is_a?(Prism::InterpolatedStringNode)
        end
      end

      def raising_finder?(call)
        return false unless call.receiver
        return true if RAISING.include?(call.name)

        call.name == :find && call.block.nil? && AST.args(call).any? && !custom_find?(call.receiver)
      end

      def custom_find?(receiver)
        constant = AST.const_name(receiver)
        return project_finders.any? unless constant

        project_finders.include?(index.resolve(constant))
      end

      def project_finders
        @project_finders ||= index.classes.select { |owner| index.methods_of(owner).key?(:find) }
      end

      def guards(statement, known)
        found = []
        AST.walk(statement) do |node, _|
          conditions = []
          conditions << node.predicate if CONDITIONALS.any? { |type| node.is_a?(type) }
          conditions << node.left if node.is_a?(Prism::AndNode) || node.is_a?(Prism::OrNode)
          conditions.each { |condition| truth_tests(condition) { |test| found << describe(test) } }
          if node.is_a?(Prism::CallNode) && node.safe_navigation? && node.receiver.is_a?(Prism::LocalVariableReadNode)
            found << [node.call_operator_loc, node.receiver.name, "`&.`"]
          end
        end
        found.filter_map do |node, name, check|
          source = known[name] or next
          next if emptiness_check?(node) && !source.never_blank

          [node, message(name, check, source.reason)]
        end
      end

      def emptiness_check?(node) = node.is_a?(Prism::CallNode) && EMPTINESS_PREDICATES.include?(node.name)

      def describe(test)
        return [test, test.name, "truthiness check"] if test.is_a?(Prism::LocalVariableReadNode)

        [test, test.receiver.name, "`#{test.name}`"]
      end

      def truth_tests(condition, &block)
        case condition
        when Prism::LocalVariableReadNode then yield condition
        when Prism::ParenthesesNode then AST.statements(condition.body).each { |inner| truth_tests(inner, &block) }
        when Prism::AndNode, Prism::OrNode
          truth_tests(condition.left, &block)
          truth_tests(condition.right, &block)
        when Prism::CallNode
          if condition.name == :! then truth_tests(condition.receiver, &block)
          elsif nil_predicate?(condition) then yield condition
          end
        end
      end

      def nil_predicate?(call)
        NIL_PREDICATES.include?(call.name) && call.arguments.nil? && call.receiver.is_a?(Prism::LocalVariableReadNode)
      end

      def message(name, check, reason)
        "#{check} on `#{name}`, just assigned from #{reason}: " \
          "this handles a case that cannot happen. Remove it, or use the call that returns nil if absence is expected"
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
