# frozen_string_literal: true

module Rubyslop
  module Rules
    class RouteActionMismatch < Rule
      meta id: "Rails/RouteActionMismatch", severity: :warning,
           summary: "Route without an action, or public controller action without a route"

      def applies_to?(file)
        file.relative_path.match?(%r{(\A|/)config/routes(\.rb|/.+\.rb)\z}) || file.controller?
      end

      def check(file)
        routes = project.routes
        return [] unless routes.any?

        file.controller? ? unrouted_actions(file, routes) : missing_actions(file, routes)
      end

      private

      def missing_actions(file, routes)
        missing = routes.routes.select { |route| route.path == file.relative_path && missing?(route, routes) }
        missing.group_by { |route| [route.line, route.controller] }.map do |(line, controller), group|
          offense(file, Location.new(line, 0), missing_message(group, controller))
        end
      end

      def missing?(route, routes)
        return false if routes.external_controllers.include?(route.controller)

        class_name = controller_class(route.controller)
        unless index.classes.include?(class_name)
          return !route.controller.include?("/") || index.project_constant?(camelize(route.controller.split("/").first))
        end

        index.method_lookup(class_name, route.action.to_sym) == :missing && !project.template?(route.controller, route.action)
      end

      def missing_message(group, controller)
        class_name = controller_class(controller)
        actions = group.map(&:action).uniq
        label = group.first.source
        unless index.classes.include?(class_name)
          return "`#{label}` routes to #{class_name}, which doesn't exist"
        end

        if label.start_with?("resource")
          "`#{label}` routes #{actions.join(', ')} to #{class_name}, which doesn't define " \
            "#{actions.size == 1 ? 'it' : 'them'}; list the real actions with `only:`"
        else
          "`#{label}` routes to `#{controller}##{actions.first}`, but #{class_name} has no public " \
            "`#{actions.first}` action or template"
        end
      end

      def unrouted_actions(file, routes)
        return [] unless routes.complete?

        offenses = []
        each_controller_class(file) do |node, full|
          path = underscore(full.delete_suffix("Controller"))
          next if full == "ApplicationController" || routes.external_controllers.include?(path) ||
                  index.extended?(full.split("::").last)

          unless routes.controller_routed?(path)
            offenses << offense(file, node.constant_path, "No route reaches #{full}; delete it or route it")
            next
          end

          public_defs(node, full).each do |definition|
            next if routes.routed?(path, definition.name.to_s)

            offenses << offense(file, definition.name_loc,
                                "`#{definition.name}` is public, so it is an action, but no route reaches it; " \
                                "make it private or route it")
          end
        end
        offenses
      end

      def each_controller_class(file)
        AST.walk(file.ast) do |node, ancestors|
          next unless node.is_a?(Prism::ClassNode)

          names = [*ancestors.grep(Prism::ClassNode), *ancestors.grep(Prism::ModuleNode), node]
                  .sort_by { |scope| scope.location.start_offset }.map { |scope| AST.const_name(scope.constant_path) }
          full = names.compact.join("::")
          yield node, full if full.end_with?("Controller") && index.classes.include?(full)
        end
      end

      def public_defs(node, full)
        AST.statements(node.body).grep(Prism::DefNode).select do |definition|
          definition.receiver.nil? && index.methods_of(full)[definition.name] == :public
        end
      end

      def controller_class(controller) = "#{controller.split('/').map { |part| camelize(part) }.join('::')}Controller"

      def acronyms = project.routes.acronyms

      def camelize(word) = word.split("_").map { |part| acronyms[part] || part.capitalize }.join

      def underscore(name)
        name.split("::").map do |part|
          part = part.gsub(acronym_pattern) { "#{'_' if $1}#{$2.downcase}" } if acronyms.any?
          part.gsub(/([A-Z\d]+)([A-Z][a-z])/, '\1_\2').gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
        end.join("/")
      end

      def acronym_pattern
        @acronym_pattern ||= /(?:(?<=([A-Za-z\d]))|\b)(#{Regexp.union(acronyms.values).source})(?=\b|[^a-z])/
      end

      Location = Data.define(:start_line, :start_column)
    end
  end
end
