# frozen_string_literal: true

module Rubyslop
  class Index
    VISIBILITY_CALLS = %i[private protected public].freeze
    ATTR_CALLS = %i[attr_reader attr_writer attr_accessor].freeze
    MIXIN_CALLS = %i[include extend prepend].freeze
    SHARED_INCLUDES = %i[it_behaves_like it_should_behave_like include_examples include_context].freeze

    def initialize
      @classes = {}
      @by_short_name = Hash.new { |hash, key| hash[key] = [] }
      @inherited = Set.new
      @mixed_in = Set.new
      @spec_helpers = {}
      @superclasses = {}
      @mixins = Hash.new { |hash, key| hash[key] = [] }
      @dynamic = Set.new
      @config_files = []
      @words = Set.new
      @shared_names = Set.new
      @shared_patterns = []
      @shared_unknown = false
    end

    def shared_included?(name)
      @shared_unknown || @shared_names.include?(name) || @shared_patterns.any? { |pattern| pattern.match?(name) }
    end

    def word?(word) = @words.include?(word)

    attr_reader :config_files

    def config_file(suffix) = @config_files.find { |file| file.relative_path.end_with?(suffix) }

    def classes = @classes.keys

    def methods_of(full) = @classes.fetch(full, {})

    def method_lookup(full, method_name, seen = Set.new)
      return :unknown if full.nil? || @dynamic.include?(full)
      return :missing if seen.include?(full)

      seen << full
      visibility = methods_of(full)[method_name]
      return visibility == :public ? :found : :missing if visibility

      results = @mixins[full].map { |mixin| method_lookup(resolve(mixin), method_name, seen) }
      results << superclass_lookup(full, method_name, seen)
      return :found if results.include?(:found)

      results.include?(:unknown) ? :unknown : :missing
    end

    def expectation_helpers
      @expectation_helpers ||= begin
        found = @spec_helpers.select { |_, (direct, _)| direct }.keys.to_set
        loop do
          added = @spec_helpers.keys.select { |name| !found.include?(name) && @spec_helpers[name][1].intersect?(found) }
          break found if added.empty?

          found.merge(added)
        end
      end
    end

    def add(file)
      @words.merge(file.code_words)
      @config_files << file if file.relative_path.match?(%r{(\A|/)config/})
      if file.test_code?
        index_expectation_helpers(file.ast)
        index_shared_includes(file.ast)
        scan_mixins(file.ast)
      else
        scan(file.ast, [])
      end
    end

    def resolve(name, nesting = nil)
      return nil if name.nil?
      return lexical(name, nesting) if nesting

      name = name.delete_prefix("::")
      return name if @classes.key?(name)

      @by_short_name[name.split("::").last].find { |full| full.end_with?("::#{name}") }
    end

    def project_constant?(name, nesting = nil) = !resolve(name, nesting).nil?

    def private_method?(owner, method_name, anywhere: true)
      full = resolve(owner)
      return @classes[full][method_name] == :private if full && @classes[full].key?(method_name)
      return false unless anywhere

      visibilities = visibilities_of(method_name)
      !visibilities.empty? && visibilities.all?(:private)
    end

    def extended?(name)
      short = name.split("::").last
      @inherited.include?(short) || @mixed_in.include?(short)
    end

    private

    FRAMEWORK_BASES = %w[ActionController::Base ActionController::API ActionController::Metal].freeze

    def lexical(name, nesting)
      candidates = if name.start_with?("::")
                     [name.delete_prefix("::")]
                   else
                     [*nesting.reverse.map { |scope| "#{scope}::#{name}" }, name]
                   end
      candidates.find { |full| @classes.key?(full) }
    end

    def superclass_lookup(full, method_name, seen)
      superclass = @superclasses[full] or return :missing
      return :missing if FRAMEWORK_BASES.include?(superclass.delete_prefix("::"))

      method_lookup(resolve(superclass), method_name, seen)
    end

    def visibilities_of(method_name)
      @classes.each_value.filter_map { |methods| methods[method_name] }
    end

    def define(owner, method_name, visibility)
      @classes[owner][method_name] = visibility
    end

    def scan(node, namespace)
      case node
      when Prism::ClassNode, Prism::ModuleNode
        scan_namespace(node, namespace)
      when nil
        nil
      else
        node.compact_child_nodes.each { |child| scan(child, namespace) }
      end
    end

    def scan_namespace(node, namespace)
      local = AST.const_name(node.constant_path) or return
      full = [*namespace, local].join("::")
      unless @classes.key?(full)
        @classes[full] = {}
        @by_short_name[full.split("::").last] << full
      end
      if node.is_a?(Prism::ClassNode) && (superclass = AST.const_name(node.superclass))
        @inherited << superclass.split("::").last
        @superclasses[full] = superclass
      end
      scan_body(node.body, full)
    end

    def scan_body(body, owner)
      visibility = :public
      AST.statements(body).each do |statement|
        case statement
        when Prism::DefNode
          @dynamic << owner if statement.name == :method_missing
          define(owner, statement.name, statement.receiver ? :public : visibility)
        when Prism::SingletonClassNode
          scan_body(statement.body, owner)
        when Prism::AliasMethodNode
          (name = AST.symbol_value(statement.new_name)) && define(owner, name, visibility)
        when Prism::ClassNode, Prism::ModuleNode
          scan(statement, owner.split("::"))
        when Prism::CallNode
          visibility = scan_call(statement, owner, visibility)
        else
          scan(statement, owner.split("::"))
        end
      end
    end

    def scan_call(call, owner, visibility)
      if call.receiver.nil? && VISIBILITY_CALLS.include?(call.name)
        arguments = AST.args(call)
        return call.name if arguments.empty?

        arguments.each { |argument| apply_visibility(argument, owner, call.name) }
      elsif call.receiver.nil? && ATTR_CALLS.include?(call.name)
        define_attrs(call, owner, visibility)
      elsif call.receiver.nil? && MIXIN_CALLS.include?(call.name)
        AST.args(call).each { |arg| (name = AST.const_name(arg)) && mixin(owner, name, call.name) }
      elsif call.receiver.nil? && call.name == :alias_method
        (name = AST.symbol_value(AST.args(call).first)) && define(owner, name, visibility)
      elsif call.receiver.nil? && call.name == :define_method
        @dynamic << owner
      else
        scan(call, owner.split("::"))
      end
      visibility
    end

    def mixin(owner, name, kind)
      @mixed_in << name.split("::").last
      @mixins[owner] << name unless kind == :extend
    end

    def apply_visibility(argument, owner, visibility)
      case argument
      when Prism::DefNode then define(owner, argument.name, visibility)
      when Prism::CallNode then define_attrs(argument, owner, visibility) if ATTR_CALLS.include?(argument.name)
      else (name = AST.symbol_value(argument)) && define(owner, name, visibility)
      end
    end

    def define_attrs(call, owner, visibility)
      AST.args(call).each do |argument|
        name = AST.symbol_value(argument) or next
        define(owner, name, visibility) unless call.name == :attr_writer
        define(owner, :"#{name}=", visibility) unless call.name == :attr_reader
      end
    end

    def scan_mixins(ast)
      AST.each_call(ast) do |call|
        next unless call.receiver.nil? && MIXIN_CALLS.include?(call.name)

        AST.args(call).each { |arg| (name = AST.const_name(arg)) && @mixed_in << name.split("::").last }
      end
    end

    def index_shared_includes(ast)
      AST.each_call(ast) do |call|
        next unless SHARED_INCLUDES.include?(call.name)

        case (name = AST.args(call).first)
        when Prism::StringNode, Prism::SymbolNode then @shared_names << name.unescaped
        when Prism::InterpolatedStringNode then @shared_patterns << interpolated_pattern(name)
        when nil then nil
        else @shared_unknown = true
        end
      end
    end

    def interpolated_pattern(node)
      parts = node.parts.map { |part| part.is_a?(Prism::StringNode) ? Regexp.escape(part.unescaped) : ".*" }
      Regexp.new("\\A#{parts.join}\\z")
    end

    def index_expectation_helpers(ast)
      AST.walk(ast) do |node, _|
        next unless node.is_a?(Prism::DefNode)

        direct = false
        calls = Set.new
        AST.each_call(node) do |call|
          direct ||= RSpecDSL.builtin_expectation?(call) || RSpecDSL.receiver_expectation?(call)
          calls << call.name if call.receiver.nil?
        end
        previous_direct, previous_calls = @spec_helpers[node.name]
        @spec_helpers[node.name] = [direct || previous_direct, calls.merge(previous_calls || [])]
      end
    end
  end
end
