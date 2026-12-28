require 'prism'
require_relative 'associations'
require_relative 'records'

module SteepKit
  module Boundaries
    # Walks one parsed file, recording the constants it defines and the constant names it mentions.
    class Walker < Prism::Visitor
      CLASS_NAME = /\A(::)?[A-Z]\w*(::[A-Z]\w*)*\z/
      CONSTANTIZE = %i[constantize safe_constantize].freeze
      PATH_NODES = [Prism::ConstantPathNode, Prism::ConstantPathTargetNode].freeze
      HASH_NODES = [Prism::KeywordHashNode, Prism::HashNode].freeze

      attr_reader :definitions, :references

      def initialize(known:, associations:, line_offset: 0)
        super()
        @known = known
        @associations = associations
        @line_offset = line_offset
        @definitions = []
        @references = []
        @scopes = []
        @lexical = [].freeze
        @deferred = false
      end

      def deferred?
        @deferred
      end

      def visit_class_node(node)
        node.superclass&.accept(self)
        enter(node.constant_path, node.body)
      end

      def visit_module_node(node)
        enter(node.constant_path, node.body)
      end

      def visit_constant_read_node(node)
        reference(:constant, [node.name.to_s], false, node)
      end

      def visit_constant_path_node(node)
        segments, absolute = path_of(node)
        return visit_root(node) unless segments

        reference(:constant, segments, absolute, node)
      end

      def visit_constant_write_node(node)
        define([node.name.to_s], false, node)
        node.value.accept(self)
      end
      alias visit_constant_or_write_node visit_constant_write_node
      alias visit_constant_and_write_node visit_constant_write_node
      alias visit_constant_operator_write_node visit_constant_write_node

      def visit_constant_path_write_node(node)
        define_path(node.target)
        node.value.accept(self)
      end
      alias visit_constant_path_or_write_node visit_constant_path_write_node
      alias visit_constant_path_and_write_node visit_constant_path_write_node
      alias visit_constant_path_operator_write_node visit_constant_path_write_node

      def visit_constant_target_node(node)
        define([node.name.to_s], false, node)
      end

      def visit_constant_path_target_node(node)
        define_path(node)
      end

      def visit_call_node(node)
        constantized(node)
        association(node)
        super
      end

      def visit_assoc_node(node)
        class_name = literal(node.value) if option?(node, 'class_name')
        string_reference(class_name, node.value) if class_name
        super
      end

      private

      def enter(path_node, body)
        segments, absolute = path_of(path_node)
        unless segments
          path_node.accept(self)
          return body&.accept(self)
        end

        push_scope(define(segments, absolute, path_node))
        body&.accept(self)
        pop_scope
      end

      def define_path(target)
        segments, absolute = path_of(target)
        segments ? define(segments, absolute, target) : visit_root(target)
      end

      def define(segments, absolute, node)
        segments, absolute = normalize(segments, absolute)
        fqn, anchored = qualify(segments, absolute)
        @definitions << Definition.new(fqn:, line: line_of(node), written: segments.size)
        @known.merge(prefixes(fqn)) if anchored
        fqn
      end

      # [fqn, anchored]: anchored when the name does not depend on a name this file has not seen yet.
      def qualify(segments, absolute)
        path = segments.join('::')
        return [path, true] if absolute || @scopes.empty?
        return ["#{@scopes.last}::#{path}", true] if segments.one?

        @deferred = true
        scope = @scopes.reverse_each.find { |candidate| @known.include?("#{candidate}::#{segments.first}") }
        scope ? ["#{scope}::#{path}", true] : [path, false]
      end

      def prefixes(fqn)
        parts = fqn.split('::')
        Array.new(parts.size) { |index| parts.first(index + 1).join('::') }
      end

      def reference(kind, segments, absolute, node)
        segments, absolute = normalize(segments, absolute)
        @references << NameReference.new(kind:, names: segments.freeze, absolute:, scopes: @lexical, line: line_of(node))
      end

      def constantized(node)
        value = literal(node.receiver) if CONSTANTIZE.include?(node.name)
        string_reference(value, node.receiver) if value
      end

      # The value of a plain string literal, possibly in parentheses.
      def literal(node)
        node = node.body.body.first if node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode) && node.body.body.one?
        node.unescaped if node.is_a?(Prism::StringNode)
      end

      def string_reference(value, node)
        return unless value.match?(CLASS_NAME)

        reference(:string, value.delete_prefix('::').split('::'), value.start_with?('::'), node)
      end

      def association(node)
        return unless Associations::MACROS.include?(node.name) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))

        first = node.arguments&.arguments&.first
        return unless first.is_a?(Prism::SymbolNode) && associated_class?(node)

        name = @associations.class_name(node.name, first.unescaped)
        reference(:association, name.split('::'), false, node) if name
      end

      def associated_class?(node)
        options = node.arguments.arguments.select { |argument| HASH_NODES.any? { |type| argument.is_a?(type) } }.flat_map(&:elements)
        options.none? { |option| option?(option, 'class_name') || (option?(option, 'polymorphic') && option.value.is_a?(Prism::TrueNode)) }
      end

      def option?(node, name)
        node.is_a?(Prism::AssocNode) && node.key.is_a?(Prism::SymbolNode) && node.key.unescaped == name
      end

      def normalize(segments, absolute)
        skip = 0
        skip += 1 while segments[skip] == 'Object' && skip < segments.size - 1
        skip.zero? ? [segments, absolute] : [segments.drop(skip), true]
      end

      # [segments, absolute] for a path made only of constants, nil when a part is dynamic.
      def path_of(node)
        segments = []
        while PATH_NODES.any? { |type| node.is_a?(type) }
          segments.unshift(node.name.to_s)
          node = node.parent
        end
        return [segments, true] if node.nil?

        [[node.name.to_s, *segments], false] if node.is_a?(Prism::ConstantReadNode)
      end

      def visit_root(node)
        node = node.parent while PATH_NODES.any? { |type| node.is_a?(type) }
        node&.accept(self)
      end

      def push_scope(fqn)
        @scopes.push(fqn)
        @lexical = @scopes.reverse.freeze
      end

      def pop_scope
        @scopes.pop
        @lexical = @scopes.reverse.freeze
      end

      def line_of(node)
        node.location.start_line - @line_offset
      end
    end
  end
end
