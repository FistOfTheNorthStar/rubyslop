# frozen_string_literal: true

module Rubyslop
  Route = Data.define(:controller, :action, :path, :line, :source)

  class Routes
    VERBS = %i[get post put patch delete match options head].freeze
    RESOURCES_ACTIONS = %w[index create new edit show update destroy].freeze
    RESOURCE_ACTIONS = %w[create new edit show update destroy].freeze
    PASSTHROUGH = %i[constraints defaults authenticate authenticated unauthenticated devise_scope as_json].freeze
    IGNORED = %i[mount require direct resolve draw_routes].freeze
    UNCOUNTABLE = %w[equipment information rice money species series fish sheep jeans police].freeze
    # why: These mirror ActiveSupport's frozen English defaults, in the order Rails tries them (last defined first).
    IRREGULAR = { "zombie" => "zombies", "move" => "moves", "sex" => "sexes", "child" => "children", "man" => "men",
                  "person" => "people" }.freeze
    PLURALS = [
      [/(quiz)\z/, '\1zes'], [/\A(oxen)\z/, '\1'], [/\A(ox)\z/, '\1en'], [/\A(m|l)ice\z/, '\1ice'],
      [/\A(m|l)ouse\z/, '\1ice'], [/(matr|vert|ind)(?:ix|ex)\z/, '\1ices'], [/(x|ch|ss|sh)\z/, '\1es'],
      [/([^aeiouy]|qu)y\z/, '\1ies'], [/(hive)\z/, '\1s'], [/(?:([^f])fe|([lr])f)\z/, '\1\2ves'], [/sis\z/, "ses"],
      [/([ti])a\z/, '\1a'], [/([ti])um\z/, '\1a'], [/(buffal|tomat)o\z/, '\1oes'], [/(bu)s\z/, '\1ses'],
      [/(alias|status)\z/, '\1es'], [/(octop|vir)i\z/, '\1i'], [/(octop|vir)us\z/, '\1i'],
      [/\A(ax|test)is\z/, '\1es'], [/s\z/, "s"], [/\z/, "s"]
    ].freeze

    Context = Data.define(:modules, :controller, :resource)

    attr_reader :routes, :external_controllers, :acronyms

    def initialize(files, api_only: false, inflections: nil)
      @files = files
      @api_only = api_only
      @uncountable = Set.new(UNCOUNTABLE)
      @irregular = {}
      @acronyms = {}
      read_inflections(inflections) if inflections
      @routes = []
      @external_controllers = Set.new
      @concerns = {}
      @complete = true
      main = files.find { |file| file.relative_path.end_with?("config/routes.rb") }
      [main, *files.sort_by(&:relative_path)].compact.uniq.each do |file|
        body = draw_block(file.ast) or next
        evaluate_body(body, Context.new(modules: [], controller: nil, resource: nil), file)
      end
    end

    def any? = !@routes.empty?
    def complete? = @complete

    def routed?(controller, action)
      @routes.any? { |route| route.controller == controller && route.action == action }
    end

    def controller_routed?(controller) = @routes.any? { |route| route.controller == controller }

    private

    def draw_block(ast)
      draw = nil
      AST.each_call(ast) { |call| draw ||= call if call.name == :draw && call.block.is_a?(Prism::BlockNode) }
      draw&.block&.body
    end

    def evaluate_body(body, context, file)
      AST.statements(body).each { |statement| evaluate(statement, context, file) }
    end

    def evaluate(node, context, file)
      case node
      when Prism::CallNode
        node.receiver.nil? ? evaluate_call(node, context, file) : opaque_block(node)
      when Prism::IfNode, Prism::UnlessNode
        evaluate_body(node.statements, context, file)
        evaluate(node.respond_to?(:subsequent) ? node.subsequent : node.else_clause, context, file)
      when Prism::ElseNode
        evaluate_body(node.statements, context, file)
      when Prism::LocalVariableWriteNode, Prism::ConstantWriteNode, nil
        nil
      else
        @complete = false
      end
    end

    def evaluate_call(call, context, file)
      case call.name
      when :namespace then namespace(call, context, file)
      when :scope then scope(call, context, file)
      when :controller then controller_scope(call, context, file)
      when :resources, :resource then resources(call, context, file)
      when :member, :collection, :new, *PASSTHROUGH then evaluate_body(block(call), context, file)
      when :concern then define_concern(call)
      when :concerns then use_concerns(AST.args(call).filter_map { |arg| AST.symbol_value(arg) }, context, file)
      when :root then root(call, context, file)
      when *VERBS then verb(call, context, file)
      when :draw then draw(call, context)
      when :devise_for then devise_for(call, context)
      when *IGNORED then nil
      else @complete = false
      end
    end

    DSL = [*VERBS, :resources, :resource, :namespace, :scope, :controller, :member, :collection, :concerns, :root].freeze

    def opaque_block(call)
      routing = false
      AST.each_call(call.block) { |inner| routing ||= inner.receiver.nil? && DSL.include?(inner.name) }
      unknown if routing
    end

    def block(call) = call.block.is_a?(Prism::BlockNode) ? call.block.body : nil

    def namespace(call, context, file)
      name = AST.symbol_value(AST.args(call).first) or return unknown
      mod = keyword(call, :module, default: name.to_s)
      evaluate_body(block(call), context.with(modules: [*context.modules, *mod]), file)
    end

    def scope(call, context, file)
      mod = keyword(call, :module)
      controller = keyword(call, :controller)
      inner = context.with(modules: [*context.modules, *mod], controller: controller || context.controller)
      evaluate_body(block(call), inner, file)
    end

    def controller_scope(call, context, file)
      name = AST.symbol_value(AST.args(call).first) or return unknown
      evaluate_body(block(call), context.with(controller: name.to_s), file)
    end

    def resources(call, context, file)
      plural = call.name == :resources
      names = AST.args(call).reject { |arg| arg.is_a?(Prism::KeywordHashNode) }.map { |arg| AST.symbol_value(arg) }
      return unknown if names.empty? || names.any?(&:nil?)

      names.each do |name|
        base = keyword(call, :controller) || (plural ? name.to_s : pluralize(name.to_s))
        controller = [*context.modules, *keyword(call, :module), base].join("/")
        default_actions(call, plural).each { |action| add(controller, action, call, file, "#{call.name} :#{name}") }
        inner = context.with(modules: [*context.modules, *keyword(call, :module)], controller: nil, resource: controller)
        use_concerns(Array(keyword(call, :concerns)), inner, file)
        evaluate_body(block(call), inner, file)
      end
    end

    def default_actions(call, plural)
      actions = plural ? RESOURCES_ACTIONS : RESOURCE_ACTIONS
      actions -= %w[new edit] if @api_only
      only = keyword(call, :only)
      except = keyword(call, :except)
      return [] if computed?(call, :only, only) || computed?(call, :except, except)

      actions &= Array(only).map(&:to_s) unless only.nil?
      actions -= Array(except).map(&:to_s) unless except.nil?
      actions
    end

    def computed?(call, key, value)
      node = keyword_node(call, key)
      !node.nil? && !node.is_a?(Prism::NilNode) && (value.nil? || Array(value).any?(&:nil?))
    end

    def define_concern(call)
      name = AST.symbol_value(AST.args(call).first)
      name && block(call) ? @concerns[name] = block(call) : unknown
    end

    def use_concerns(names, context, file)
      names.each do |name|
        body = @concerns[name.to_sym] or next unknown
        evaluate_body(body, context, file)
      end
    end

    def root(call, context, file)
      target = AST.args(call).first
      target = keyword(call, :to) if target.is_a?(Prism::KeywordHashNode)
      target = target.unescaped if target.is_a?(Prism::StringNode)
      add_target(target, context, call, file, "root")
    end

    def verb(call, context, file)
      path_node = AST.args(call).first
      rocket = AST.keyword_args(call).find { |assoc| assoc.key.is_a?(Prism::StringNode) }
      to = rocket ? string(rocket.value) : keyword_node(call, :to)
      return if to && !to.is_a?(String)
      return add_target(to, context, call, file, "#{call.name} #{rocket&.key&.unescaped || path_label(path_node)}") if to

      controller = keyword(call, :controller)
      action = keyword(call, :action) || action_from(path_node)
      if controller
        add([*context.modules, controller].join("/"), action, call, file, "#{call.name} #{path_label(path_node)}")
      elsif (owner = context.controller || context.resource)
        owner = [*context.modules, owner].join("/") if context.controller
        action ? add(owner, action, call, file, "#{call.name} #{path_label(path_node)}") : unknown
      else
        add_path_route(path_node, context, call, file)
      end
    end

    def add_path_route(path_node, context, call, file)
      literal = path_node.is_a?(Prism::StringNode) || path_node.is_a?(Prism::SymbolNode)
      segments = literal ? path_node.unescaped.delete_prefix("/").split("/") : []
      return unknown if segments.empty? || segments.any? { |segment| segment.match?(/[:*(]/) }
      return unknown if segments.size == 1 && context.modules.empty?

      controller = [*context.modules, *segments[0..-2]].join("/")
      add(controller, segments.last.tr("-", "_"), call, file, "#{call.name} #{path_label(path_node)}")
    end

    def add_target(target, context, call, file, label)
      return unknown unless target.is_a?(String) && target.include?("#")

      controller, action = target.split("#", 2)
      add([*context.modules, controller].join("/"), action, call, file, label)
    end

    def action_from(path_node)
      value = path_node.is_a?(Prism::StringNode) || path_node.is_a?(Prism::SymbolNode) ? path_node.unescaped : nil
      return nil if value.nil? || value.match?(%r{[:*(/]})

      value.tr("-", "_")
    end

    def path_label(node)
      case node
      when Prism::SymbolNode then ":#{node.unescaped}"
      when Prism::StringNode then node.unescaped.inspect
      else "…"
      end
    end

    def draw(call, context)
      name = AST.symbol_value(AST.args(call).first) or return unknown
      file = @files.find { |candidate| candidate.relative_path.end_with?("config/routes/#{name}.rb") } or return unknown
      evaluate_body(file.ast.statements, context, file)
    end

    def devise_for(call, context)
      controllers = keyword_node(call, :controllers)
      return unless controllers.is_a?(Prism::HashNode)

      controllers.elements.grep(Prism::AssocNode).each do |assoc|
        target = string(assoc.value)
        @external_controllers << [*context.modules, target].join("/") if target.is_a?(String)
      end
    end

    def add(controller, action, call, file, label)
      @routes << Route.new(controller:, action: action.to_s, path: file.relative_path, line: call.location.start_line, source: label)
    end

    def keyword(call, key, default: nil)
      node = keyword_node(call, key)
      return default if node.nil?

      literal(node)
    end

    def keyword_node(call, key)
      node = AST.keyword_arg(call, key)
      node.is_a?(Prism::StringNode) ? node.unescaped : node
    end

    def literal(node)
      case node
      when String then node
      when Prism::SymbolNode, Prism::StringNode then node.unescaped
      when Prism::ArrayNode then node.elements.map { |element| literal(element) }
      when Prism::NilNode then nil
      else unknown
      end
    end

    def string(node) = node.is_a?(Prism::StringNode) ? node.unescaped : node

    def unknown
      @complete = false
      nil
    end

    def read_inflections(file)
      AST.each_call(file.ast) do |call|
        words = AST.args(call).flat_map { |arg| inflection_words(arg) }
        case call.name
        when :uncountable then @uncountable.merge(words)
        when :irregular then @irregular[words[0]] = words[1] if words.size == 2
        when :acronym then words.each { |word| @acronyms[word.downcase] = word }
        end
      end
    end

    def inflection_words(node)
      case node
      when Prism::ArrayNode then node.elements.flat_map { |element| inflection_words(element) }
      when Prism::StringNode, Prism::SymbolNode then [node.unescaped]
      else []
      end
    end

    def pluralize(word)
      return word if @uncountable.include?(word)

      singular, plural = [*@irregular, *IRREGULAR].find { |from, to| word.end_with?(from, to) }
      return "#{word.delete_suffix(plural).delete_suffix(singular)}#{plural}" if singular

      pattern, replacement = PLURALS.find { |rule, _| word.match?(rule) }
      word.sub(pattern, replacement)
    end
  end
end
