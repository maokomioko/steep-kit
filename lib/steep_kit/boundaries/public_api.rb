require 'prism'
require_relative '../value_classes'

module SteepKit
  module Boundaries
    # Determines which inline RBS annotations in a file belong to its public API surface
    # (excluding ivars, method/block/lambda bodies, private/protected methods & attributes,
    # `private_class_method` methods, and `private_constant` declarations).
    class PublicApi
      ATTR_MACROS = %i[attr_reader attr_writer attr_accessor].to_set.freeze
      MODIFIERS = %i[public protected private].to_set.freeze
      CLASS_MODIFIERS = %i[public_class_method private_class_method].to_set.freeze

      # Visibility snapshot for one class, module, singleton-class, or `class_methods` body.
      class Scope
        def initialize(statements)
          @instance = {}
          @singleton = {}
          @private_constants = Set.new
          scan(statements)
        end

        def private_def?(node)
          return @singleton[node.name] == :private if node.receiver
          return @singleton[:new] == :private if node.name == :initialize

          visibility = @instance[node.name]
          !visibility.nil? && visibility != :public
        end

        def private_attr?(names)
          names.any? && names.none? { |sym| @instance.fetch(sym, :public) == :public }
        end

        def private_constant?(name)
          @private_constants.include?(name)
        end

        def singleton_new_visibility
          @instance[:new]
        end

        private

        def scan(statements)
          current = :public
          statements.each { |stmt| current = record(stmt, current) }
        end

        def record(stmt, current)
          if stmt.is_a?(Prism::DefNode) && stmt.receiver.nil?
            @instance[stmt.name] = current
            return current
          end

          return record_singleton_new(stmt, current) if stmt.is_a?(Prism::SingletonClassNode) && stmt.expression.is_a?(Prism::SelfNode)
          return current unless stmt.is_a?(Prism::CallNode) && stmt.receiver.nil?

          record_call(stmt, current)
        end

        def record_singleton_new(node, current)
          visibility = Scope.new(ValueClasses.statements(node)).singleton_new_visibility
          @singleton[:new] = visibility if visibility

          current
        end

        def record_call(stmt, current)
          args = stmt.arguments&.arguments
          return stmt.name if MODIFIERS.include?(stmt.name) && args.nil?

          record_modifier_args(stmt.name, current, args) if args
          current
        end

        def record_modifier_args(name, current, args)
          if ATTR_MACROS.include?(name)
            symbol_names(args).each { |sym| @instance[sym] = current }
          elsif MODIFIERS.include?(name)
            visibility_targets(args).each { |sym| @instance[sym] = name }
          elsif CLASS_MODIFIERS.include?(name)
            mark_class_methods(args, name == :private_class_method ? :private : :public)
          elsif name == :private_constant
            symbol_names(args).each { |sym| @private_constants.add(sym) }
          end
        end

        def visibility_targets(args)
          first = args.one? ? args.first : nil
          return [first.name] if first.is_a?(Prism::DefNode) && first.receiver.nil?
          return symbol_names(first.arguments&.arguments || []) if first.is_a?(Prism::CallNode) && ATTR_MACROS.include?(first.name)

          symbol_names(args)
        end

        def mark_class_methods(args, visibility)
          if args.one? && args.first.is_a?(Prism::DefNode)
            @singleton[args.first.name] = visibility
          else
            symbol_names(args).each { |sym| @singleton[sym] = visibility }
          end
        end

        def symbol_names(args)
          args.grep(Prism::SymbolNode).map { |sym| sym.unescaped.to_sym }
        end
      end

      def initialize(source, program)
        @source = source
        @internal = []
        collect_body(program, 0)
      end

      def public_annotation?(ref)
        return false if ref[:ivar]

        offset = ref[:offset]
        @internal.none? { |range| range.cover?(offset) }
      end

      private

      def collect_body(container, start_offset)
        statements = ValueClasses.statements(container)
        scope = Scope.new(statements)
        prev_end = start_offset

        statements.each do |statement|
          process_statement(statement, prev_end, scope)
          prev_end = line_end_offset(statement.location.end_offset)
        end
      end

      def process_statement(stmt, prev_end, scope)
        case stmt
        when Prism::ClassNode, Prism::ModuleNode then process_namespace(stmt, prev_end, scope)
        when Prism::SingletonClassNode then collect_body(stmt, line_end_offset(stmt.expression.location.end_offset))
        when Prism::DefNode then process_def(stmt, prev_end, scope)
        when Prism::ConstantWriteNode then process_constant_write(stmt, prev_end, scope)
        when Prism::CallNode then process_call(stmt, prev_end, scope)
        else collect_nested_blocks(stmt)
        end
      end

      def process_constant_write(stmt, prev_end, scope)
        if scope.private_constant?(stmt.name)
          mark_internal(prev_end, line_end_offset(stmt.location.end_offset))
        else
          collect_nested_blocks(stmt.value)
        end
      end

      def process_namespace(node, prev_end, scope)
        name = node.constant_path.is_a?(Prism::ConstantReadNode) ? node.constant_path.name : nil

        if name && scope.private_constant?(name)
          mark_internal(prev_end, line_end_offset(node.location.end_offset))
        else
          header_end = (node.is_a?(Prism::ClassNode) && node.superclass ? node.superclass : node.constant_path).location.end_offset
          collect_body(node, line_end_offset(header_end))
        end
      end

      def process_def(node, prev_end, scope)
        if scope.private_def?(node)
          mark_internal(prev_end, line_end_offset(node.location.end_offset))
        else
          mark_def_body(node)
        end
      end

      def mark_def_body(node)
        if node.equal_loc
          mark_internal(node.equal_loc.start_offset, line_end_offset(node.location.end_offset))
        else
          header_end = (node.rparen_loc || node.parameters&.location || node.name_loc).end_offset
          mark_internal(header_end, node.location.end_offset)
        end
      end

      def process_call(node, prev_end, scope)
        return collect_body(node.block, line_end_offset(node.block.opening_loc.end_offset)) if class_methods_call?(node)
        return process_wrapped_member(node, prev_end, scope) if wrapped_member?(node)
        return process_attr(node, prev_end, scope) if node.receiver.nil? && ATTR_MACROS.include?(node.name)

        collect_nested_blocks(node)
      end

      def class_methods_call?(node)
        node.name == :class_methods && node.receiver.nil? && node.block.is_a?(Prism::BlockNode)
      end

      def wrapped_member?(node)
        return false unless node.receiver.nil? && (MODIFIERS.include?(node.name) || CLASS_MODIFIERS.include?(node.name))

        args = node.arguments&.arguments
        return false unless args&.one?

        first = args.first
        first.is_a?(Prism::DefNode) || (first.is_a?(Prism::CallNode) && ATTR_MACROS.include?(first.name))
      end

      def process_wrapped_member(node, prev_end, scope)
        inner = node.arguments.arguments.first
        inner.is_a?(Prism::DefNode) ? process_def(inner, prev_end, scope) : process_attr(inner, prev_end, scope)
      end

      def process_attr(node, prev_end, scope)
        names = (node.arguments&.arguments || []).grep(Prism::SymbolNode).map { |sym| sym.unescaped.to_sym }
        return unless scope.private_attr?(names)

        mark_internal(prev_end, line_end_offset(node.location.end_offset))
      end

      def collect_nested_blocks(node)
        case node
        when Prism::BlockNode, Prism::LambdaNode
          mark_internal(node.location.start_offset, node.location.end_offset)
        when Prism::DefNode
          mark_def_body(node)
        else
          node.compact_child_nodes.each { |child| collect_nested_blocks(child) }
        end
      end

      def mark_internal(start_offset, end_offset)
        @internal << (start_offset..end_offset) if start_offset <= end_offset
      end

      def line_end_offset(offset)
        @source.byteindex("\n", offset) || @source.bytesize
      end
    end
  end
end
