# frozen_string_literal: true

module Rubyslop
  module Rules
    class NeverRuns < Rule
      meta id: "Spec/NeverRuns", severity: :error, summary: "Examples that RSpec never runs"

      SHARED = %i[shared_examples shared_examples_for shared_context].freeze
      TOP_LEVEL = %i[describe feature].freeze

      def applies_to?(file) = file.test_code?

      def check(file)
        unloaded(file) + unused_shared(file)
      end

      private

      def unloaded(file)
        return [] if file.spec? || !file.relative_path.match?(%r{(\A|/)spec/}) || custom_pattern?
        return [] if file.relative_path.match?(%r{(\A|/)spec/(support|shared)/})

        AST.statements(file.ast.statements).select { |node| top_level_group?(node) && examples?(node) }.map do |node|
          offense(file, node, "RSpec only loads files named `*_spec.rb`, so the examples in this file never run")
        end
      end

      def top_level_group?(node) = RSpecDSL.group?(node) && TOP_LEVEL.include?(node.name)

      def examples?(node)
        found = false
        AST.walk(node) { |child, _| found ||= RSpecDSL.example?(child) }
        found
      end

      def custom_pattern?
        return @custom_pattern if defined?(@custom_pattern)

        options = File.join(project.root, ".rspec")
        @custom_pattern = File.exist?(options) && File.read(options).match?(/--pattern|(^|\s)-P\s/)
      end

      def unused_shared(file)
        offenses = []
        AST.each_call(file.ast) do |call|
          name = shared_name(call) or next
          next if index.shared_included?(name)

          offenses << offense(file, call, "Nothing includes the shared group \"#{name}\", so its examples never run")
        end
        offenses
      end

      # why: A second argument is metadata, which makes RSpec include the group by itself wherever the metadata matches.
      def shared_name(call)
        return unless SHARED.include?(call.name) && RSpecDSL.group?(call) && AST.args(call).size == 1 && examples?(call)

        name = AST.args(call).first
        name.unescaped if name.is_a?(Prism::StringNode) || name.is_a?(Prism::SymbolNode)
      end
    end
  end
end
