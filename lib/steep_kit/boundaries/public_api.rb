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

      def initialize(source, program)
        @source = source
        @internal = []
        collect_body(program, 0)
      end

      def public_annotation?(ref)
        return false if ref.ivar?

        offset = ref.offset
        @internal.none? { |range| range.cover?(offset) }
      end

      private

      def collect_body(container, start_offset)
        statements = ValueClasses.statements(container)
        info = scan_visibility(statements)
        prev_end = start_offset
        statements.each do |statement|
          process_statement(statement, prev_end, info)
          prev_end = line_end_offset(statement.location.end_offset)
        end
      end

      def scan_visibility(statements)
        info = { instance: {}, singleton: {}, private_constants: Set.new }
        current = :public
        statements.each { |stmt| current = record_visibility(stmt, current, info) }
        info[:private_new] = info[:singleton][:new] == :private
        info
      end

      def record_visibility(stmt, current, info)
        if stmt.is_a?(Prism::DefNode) && stmt.receiver.nil?
          info[:instance][stmt.name] = current
          return current
        end
        return record_singleton_new(stmt, current, info) if stmt.is_a?(Prism::SingletonClassNode) && stmt.expression.is_a?(Prism::SelfNode)
        return current unless stmt.is_a?(Prism::CallNode) && stmt.receiver.nil?

        record_call_visibility(stmt, current, info)
      end

      def record_singleton_new(node, current, info)
        sclass = scan_visibility(ValueClasses.statements(node))
        info[:singleton][:new] = sclass[:instance][:new] if sclass[:instance].key?(:new)
        current
      end

      def record_call_visibility(stmt, current, info)
        args = stmt.arguments&.arguments
        return stmt.name if MODIFIERS.include?(stmt.name) && args.nil?

        record_modifier_args(stmt.name, current, args, info) if args
        current
      end

      def record_modifier_args(name, current, args, info)
        if ATTR_MACROS.include?(name)
          symbol_names(args).each { |sym| info[:instance][sym] = current }
        elsif MODIFIERS.include?(name)
          mark_instance_visibility(name, args, info[:instance])
        elsif CLASS_MODIFIERS.include?(name)
          mark_class_methods(args, name == :private_class_method ? :private : :public, info[:singleton])
        elsif name == :private_constant
          symbol_names(args).each { |sym| info[:private_constants].add(sym) }
        end
      end

      def mark_instance_visibility(visibility, args, instance)
        targets = visibility_targets(args)
        targets.each { |sym| instance[sym] = visibility }
      end

      def visibility_targets(args)
        first = args.one? ? args.first : nil
        return [first.name] if first.is_a?(Prism::DefNode) && first.receiver.nil?
        return symbol_names(first.arguments&.arguments || []) if attr_call?(first)

        symbol_names(args)
      end

      def attr_call?(node)
        node.is_a?(Prism::CallNode) && ATTR_MACROS.include?(node.name)
      end

      def mark_class_methods(args, visibility, singleton)
        if args.one? && args.first.is_a?(Prism::DefNode)
          singleton[args.first.name] = visibility
        else
          symbol_names(args).each { |sym| singleton[sym] = visibility }
        end
      end

      def process_statement(stmt, prev_end, info)
        case stmt
        when Prism::ClassNode, Prism::ModuleNode then process_namespace(stmt, prev_end, info)
        when Prism::SingletonClassNode then collect_body(stmt, line_end_offset(stmt.expression.location.end_offset))
        when Prism::DefNode then process_def(stmt, prev_end, info)
        when Prism::ConstantWriteNode
          if info[:private_constants].include?(stmt.name)
            mark_internal(prev_end, line_end_offset(stmt.location.end_offset))
          else
            collect_nested_blocks(stmt.value)
          end
        when Prism::CallNode then process_call(stmt, prev_end, info)
        else collect_nested_blocks(stmt)
        end
      end

      def process_namespace(node, prev_end, info)
        name = node.constant_path.is_a?(Prism::ConstantReadNode) ? node.constant_path.name : nil
        if name && info[:private_constants].include?(name)
          mark_internal(prev_end, line_end_offset(node.location.end_offset))
        else
          header_end = (node.is_a?(Prism::ClassNode) && node.superclass ? node.superclass : node.constant_path).location.end_offset
          collect_body(node, line_end_offset(header_end))
        end
      end

      def process_def(node, prev_end, info)
        if private_def?(node, info)
          mark_internal(prev_end, line_end_offset(node.location.end_offset))
        else
          mark_def_body(node)
        end
      end

      def private_def?(node, info)
        return info[:singleton][node.name] == :private if node.receiver
        return info[:private_new] if node.name == :initialize

        vis = info[:instance][node.name]
        !vis.nil? && vis != :public
      end

      def mark_def_body(node)
        if node.equal_loc
          mark_internal(node.equal_loc.start_offset, line_end_offset(node.location.end_offset))
        else
          header_end = (node.rparen_loc || node.parameters&.location || node.name_loc).end_offset
          mark_internal(header_end, node.location.end_offset)
        end
      end

      def process_call(node, prev_end, info)
        return collect_body(node.block, line_end_offset(node.block.opening_loc.end_offset)) if class_methods_call?(node)
        return process_wrapped_member(node, prev_end, info) if wrapped_member?(node)
        return process_attr(node, prev_end, info) if node.receiver.nil? && ATTR_MACROS.include?(node.name)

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

      def process_wrapped_member(node, prev_end, info)
        inner = node.arguments.arguments.first
        inner.is_a?(Prism::DefNode) ? process_def(inner, prev_end, info) : process_attr(inner, prev_end, info)
      end

      def process_attr(node, prev_end, info)
        names = symbol_names(node.arguments&.arguments || [])
        return if names.empty? || names.any? { |sym| info[:instance].fetch(sym, :public) == :public }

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

      def symbol_names(args)
        args.grep(Prism::SymbolNode).map { |sym| sym.unescaped.to_sym }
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
