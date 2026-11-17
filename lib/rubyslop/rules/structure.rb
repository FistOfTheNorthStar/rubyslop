# frozen_string_literal: true

module Rubyslop
  module Rules
    class HollowService < Rule
      meta id: "Structure/HollowService", severity: :warning,
           summary: "Service object wraps a single expression; call that directly"

      ENTRY_POINTS = %i[call perform execute run process invoke handle].freeze
      NAME_SUFFIX = /(Service|Interactor|Command|Operation|Action|UseCase)\z/

      def applies_to?(file) = !file.test_code?

      def check(file)
        offenses = []
        AST.walk(file.ast) do |node, _|
          next unless node.is_a?(Prism::ClassNode)

          name = AST.const_name(node.constant_path) or next
          next unless file.service? || name.match?(NAME_SUFFIX)

          entry = hollow_entry_point(node) or next
          offenses << offense(file, node.constant_path,
                              "#{name}##{entry.name} wraps a single expression (#{AST.source(single_statement(entry))[0, 60]}); " \
                              "call that directly instead of adding a class")
        end
        offenses
      end

      private

      def hollow_entry_point(class_node)
        defs = AST.statements(class_node.body).grep(Prism::DefNode)
        instance_defs = defs.reject { |definition| definition.receiver || definition.name == :initialize }
        return unless instance_defs.size == 1

        entry = instance_defs.first
        return unless ENTRY_POINTS.include?(entry.name)

        statement = single_statement(entry)
        return unless statement
        return if statement.location.end_line - statement.location.start_line >= 3

        entry
      end

      def single_statement(definition)
        return nil if definition.body.is_a?(Prism::BeginNode)

        statements = AST.statements(definition.body)
        statements.size == 1 ? statements.first : nil
      end
    end
  end
end
