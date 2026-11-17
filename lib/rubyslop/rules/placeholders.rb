# frozen_string_literal: true

module Rubyslop
  module Rules
    class PlaceholderValue < Rule
      meta id: "Placeholder/Value", severity: :warning, summary: "Placeholder value in shipped code"

      PATTERNS = {
        # IMPORTANT: (?![a-z0-9]) instead of \b: `_` is a word character, and placeholders love snake_case.
        /\A(?:your|my)[_\- ]?(?:api[_\- ]?)?(?:key|token|secret|password|domain|email|url|app|bucket|account)(?![a-z0-9])/i =>
          "credential/config placeholder",
        /(?<![a-z0-9])(?:api[_\- ]?key|token|secret|password)[_\- ]?here(?![a-z0-9])/i => "credential placeholder",
        /\A(?:changeme|change[_\- ]me|replace[_\- ]?me|tbd|xxx+|placeholder|dummy|lorem ipsum.*)\z/i => "placeholder string",
        /\blorem ipsum\b/i => "placeholder text",
        %r{\Ahttps?://(?:[\w-]+\.)*(?:example\.(?:com|org|net)|your[-_]?(?:domain|api|app|server))\b}i =>
          "example URL",
        /\A[\w.+-]+@example\.(?:com|org|net)\z/i => "example email address"
      }.freeze

      def applies_to?(file) = !file.test_code?

      def check(file)
        offenses = []
        AST.walk(file.ast) do |node, _|
          next unless node.is_a?(Prism::StringNode)

          value = node.unescaped
          _, reason = PATTERNS.find { |pattern, _| value.match?(pattern) }
          offenses << offense(file, node, "Placeholder value in shipped code (#{reason}): #{value.inspect}") if reason
        end
        offenses
      end
    end

    class Unfinished < Rule
      meta id: "Placeholder/Unfinished", severity: :warning, summary: "Unfinished implementation"

      COMMENT = Regexp.union(
        /\A#\s*(?:TODO|FIXME)\b.*\b(?:implement|real (?:logic|implementation)|actual (?:logic|implementation))/i,
        /\A#\s*(?:implement(?:ation)? (?:goes |logic )?here|your (?:code|logic) here|add (?:\w+ ){0,3}logic here)/i
      )

      def applies_to?(file) = !file.test_code?

      def check(file)
        comment_offenses(file) + abstract_offenses(file)
      end

      private

      def comment_offenses(file)
        file.comments.filter_map do |comment|
          offense(file, comment, "Unfinished implementation: #{comment.slice.strip}") if comment.slice.match?(COMMENT)
        end
      end

      def abstract_offenses(file)
        offenses = []
        AST.walk(file.ast) do |node, ancestors|
          next unless node.is_a?(Prism::CallNode) && node.name == :raise && node.receiver.nil?
          next unless AST.const_name(AST.args(node).first) == "NotImplementedError"

          owner = owner_name(ancestors) or next
          next if index.extended?(owner)

          offenses << offense(file, node,
                              "#{owner} raises NotImplementedError, but nothing in the project subclasses or includes it")
        end
        offenses
      end

      def owner_name(ancestors)
        names = ancestors.grep(Prism::ClassNode).concat(ancestors.grep(Prism::ModuleNode))
                         .sort_by { |node| node.location.start_offset }
                         .filter_map { |node| AST.const_name(node.constant_path) }
        names.empty? ? nil : names.join("::")
      end
    end
  end
end
