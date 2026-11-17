# frozen_string_literal: true

module Rubyslop
  module AST
    module_function

    # why: One ancestors array is reused between yields to avoid allocating per node, so dup it if you keep it.
    def walk(node, ancestors = [], &block)
      return if node.nil?

      yield node, ancestors
      ancestors.push(node)
      node.compact_child_nodes.each { |child| walk(child, ancestors, &block) }
      ancestors.pop
    end

    def each_call(node)
      walk(node) { |n, _| yield n if n.is_a?(Prism::CallNode) }
    end

    def const_name(node)
      case node
      when Prism::ConstantReadNode
        node.name.to_s
      when Prism::ConstantPathNode
        return node.name.to_s if node.parent.nil?

        parent = const_name(node.parent)
        parent && "#{parent}::#{node.name}"
      end
    end

    def symbol_value(node)
      case node
      when Prism::SymbolNode, Prism::StringNode then node.unescaped.to_sym
      end
    end

    def args(call)
      call.arguments&.arguments || []
    end

    def keyword_args(call)
      args(call).grep(Prism::KeywordHashNode).flat_map(&:elements).grep(Prism::AssocNode)
    end

    def keyword_arg(call, key)
      keyword_args(call).find { |assoc| symbol_value(assoc.key) == key }&.value
    end

    def statements(node)
      case node
      when nil then []
      when Prism::StatementsNode then node.body
      when Prism::BeginNode then node.statements&.body || []
      else [node]
      end
    end

    def block_body(call)
      call.block.is_a?(Prism::BlockNode) ? statements(call.block.body) : []
    end

    def call_named?(node, *names)
      node.is_a?(Prism::CallNode) && names.include?(node.name)
    end

    def bare_call?(node, *names)
      call_named?(node, *names) && node.receiver.nil?
    end

    def source(node)
      node&.slice&.gsub(/\s+/, " ")
    end
  end
end
