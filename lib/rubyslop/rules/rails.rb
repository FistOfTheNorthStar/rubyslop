# frozen_string_literal: true

module Rubyslop
  module Rules
    class RenderWholeRecord < Rule
      meta id: "Rails/RenderWholeRecord", severity: :warning,
           summary: "Renders a whole record as JSON; every attribute becomes public API"

      FINDERS = %i[find find_by find_by! first last all where order includes limit take].freeze
      IVAR_WRITES = [Prism::InstanceVariableWriteNode, Prism::InstanceVariableOrWriteNode].freeze

      def applies_to?(file) = file.controller?

      def check(file)
        offenses = []
        AST.walk(file.ast) do |call, ancestors|
          next unless AST.bare_call?(call, :render)

          value = AST.keyword_arg(call, :json) or next
          next unless whole_record?(value, ancestors.reverse.find { |node| node.is_a?(Prism::DefNode) }, file)

          offenses << offense(file, value,
                              "`render json: #{value.slice}` exposes every attribute. " \
                              "Choose the fields (as_json(only: ...), a serializer, or jbuilder)")
        end
        offenses
      end

      private

      def whole_record?(node, definition, file)
        case node
        when Prism::LocalVariableReadNode
          assigned_values(definition, [Prism::LocalVariableWriteNode], node.name).any? { |value| record_lookup?(value) }
        when Prism::InstanceVariableReadNode
          values = assigned_values(file.ast, IVAR_WRITES, node.name)
          values.any? && values.all? { |value| record_lookup?(value) }
        else
          record_lookup?(node)
        end
      end

      def assigned_values(scope, write_classes, name)
        values = []
        AST.walk(scope) { |node, _| values << node.value if write_classes.include?(node.class) && node.name == name }
        values
      end

      def record_lookup?(node)
        return false unless node.is_a?(Prism::CallNode)

        chain = node
        chain = chain.receiver while chain.is_a?(Prism::CallNode) && FINDERS.include?(chain.name) && chain.receiver
        FINDERS.include?(node.name) && !chain.equal?(node) && (AST.const_name(chain) || chain.is_a?(Prism::CallNode))
      end
    end

    class BroadAuthSkip < Rule
      meta id: "Rails/BroadAuthSkip", severity: :error,
           summary: "Skips an authentication/authorization callback for every action"

      GUARD = /auth|login|logged_in|sign(ed)?_in|verify|require_|ensure_|check_|permission|policy|tenant|csrf|forgery/

      def applies_to?(file) = file.controller?

      def check(file)
        offenses = []
        AST.each_call(file.ast) do |call|
          next unless AST.bare_call?(call, :skip_before_action, :skip_around_action, :skip_after_action)
          next if AST.keyword_arg(call, :only) || justified?(file, call.location.start_line)

          AST.args(call).each do |arg|
            name = AST.symbol_value(arg) or next
            next unless name.to_s.match?(GUARD)

            scope = AST.keyword_arg(call, :except) ? "every action except a few" : "every action"
            offenses << offense(file, arg, "`#{call.name} :#{name}` disables it for #{scope}; " \
                                           "list them with `only:`, or say why above the line")
          end
        end
        offenses
      end

      private

      def justified?(file, line)
        file.comments.any? do |comment|
          comment_line = comment.location.start_line
          comment_line == line || (comment_line == line - 1 && file.lines[comment_line - 1].lstrip.start_with?("#"))
        end
      end
    end

    class OutdatedIdiom < Rule
      meta id: "Rails/OutdatedIdiom", severity: :warning,
           summary: "Outdated Rails idiom for this Rails version"

      def applies_to?(file) = !file.relative_path.match?(%r{(\A|/)db/migrate/})

      def check(file)
        offenses = []
        AST.each_call(file.ast) do |call|
          message = outdated(call)
          offenses << offense(file, call.message_loc || call, message) if message
        end
        offenses
      end

      private

      def outdated(call)
        receiver = AST.source(call.receiver)
        case call.name
        when :secrets
          "`Rails.application.secrets` was removed in Rails 7.2; use credentials or ENV" if receiver == "Rails.application"
        when :update_attributes, :update_attributes!
          "`#{call.name}` was removed in Rails 6.1; use `update`"
        when :before_filter, :after_filter, :around_filter, :skip_before_filter
          "`#{call.name}` was removed in Rails 5.1; use `#{call.name.to_s.sub('filter', 'action')}`" if call.receiver.nil?
        when :connection
          if receiver&.match?(/\A(::)?ActiveRecord::Base\z/) && project.rails_at_least?("7.2")
            "`ActiveRecord::Base.connection` is soft-deprecated since Rails 7.2; use `with_connection` or `lease_connection`"
          end
        when :cache_classes=
          "`config.cache_classes` is deprecated since Rails 7.1; use `config.enable_reloading`" if receiver == "config"
        when :to_s
          # why: A string argument is a BigDecimal notation such as to_s("F"), not a Rails format name.
          format = AST.args(call).first
          "`to_s(:#{format.unescaped})` was removed in Rails 7.1; use `to_fs(:#{format.unescaped})`" if
            format.is_a?(Prism::SymbolNode)
        when :permit
          strong_params_message(call)
        end
      end

      def strong_params_message(call)
        return unless project.rails_at_least?("8.0")
        return unless AST.call_named?(call.receiver, :require) && AST.source(call.receiver.receiver) == "params"

        key = AST.symbol_value(AST.args(call.receiver).first)
        "Rails 8: `params.expect(#{key}: [...])` replaces `params.require(:#{key}).permit(...)` " \
          "and answers malformed params with 400 instead of 500"
      end
    end
  end
end
