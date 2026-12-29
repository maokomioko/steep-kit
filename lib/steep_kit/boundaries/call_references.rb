require 'prism'
require_relative 'association_references'
require_relative 'associations'
require_relative '../conventions'

module SteepKit
  module Boundaries
    # Extracts constant and file references from Ruby call and option-hash AST nodes (`class_name:`/`source_type:`,
    # `constantize`, `const_get`, `require*`, and Active Record associations).
    module CallReferences
      include AssociationReferences

      CONSTANTIZE = %i[constantize safe_constantize].to_set.freeze
      CONST_READS = %i[const_get const_defined? const_source_location safe_const_get].to_set.freeze
      CONST_MUTATIONS = %i[const_set remove_const].to_set.freeze
      CONST_LOOKUPS = (CONST_READS | CONST_MUTATIONS).freeze
      TOP_RECEIVERS = [%w[Object], %w[Module], %w[Kernel]].to_set.freeze
      REQUIRES = %i[require require_relative].to_set.freeze
      INTERESTING_CALLS = (CONSTANTIZE | CONST_LOOKUPS | REQUIRES | Associations::MACROS | [:with_options]).freeze

      def visit_call_node(node)
        name = node.name
        return super unless INTERESTING_CALLS.include?(name)
        return if with_options_call?(node)

        dispatch_call(name, node)
        super
      end

      def visit_assoc_node(node)
        if option?(node, 'class_name') || option?(node, 'source_type')
          value = literal_name(node.value)
          string_reference(value, node.value, absolute: false) if value
        end

        super
      end

      private

      def dispatch_call(name, node)
        if CONSTANTIZE.include?(name)
          constantized(node)
        elsif CONST_LOOKUPS.include?(name)
          const_lookup(node)
        elsif REQUIRES.include?(name)
          file_require(node)
        elsif Associations::MACROS.include?(name)
          association(node)
        end
      end

      def file_require(node)
        return unless self_or_bare?(node)

        target = literal_string(first_arg(node))
        @requires << { kind: node.name, target:, line: line_of(node) } if target && !target.empty?
      end

      def constantized(node)
        if (value = literal_string(node.receiver)&.strip)
          string_reference(value, node.receiver, absolute: true)
        elsif inflector_receiver?(node.receiver) && (value = literal_string(first_arg(node))&.strip)
          string_reference(value, first_arg(node), absolute: true)
        end
      end

      def inflector_receiver?(receiver)
        segments, = path_of(receiver)
        segments&.last == 'Inflector'
      end

      def const_lookup(node)
        arg = first_arg(node)
        value = literal_name(arg)&.strip
        return unless value&.match?(Conventions::CONSTANT_PATH)

        kind = CONST_MUTATIONS.include?(node.name) ? :definition : :string
        return string_reference(value, arg, absolute: false, kind:) if self_or_bare?(node)

        receiver_path = path_of(node.receiver)
        receiver_const_lookup(receiver_path, value, arg, node, kind) if receiver_path
      end

      def receiver_const_lookup(receiver_path, value, arg, node, kind)
        segments, absolute = normalize(*receiver_path)
        return string_reference(value, arg, absolute: true, kind:) if value.start_with?('::') || TOP_RECEIVERS.include?(segments)

        reference(kind, segments + value.split('::'), absolute, node)
      end

      def string_reference(value, node, absolute:, kind: :string)
        return unless value.match?(Conventions::CONSTANT_PATH)

        segments = value.delete_prefix('::').split('::')
        reference(kind, segments, absolute || value.start_with?('::'), node)
      end

      def option?(node, name)
        return false unless node.is_a?(Prism::AssocNode)

        key = node.key
        (key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)) && key.unescaped == name
      end

      def literal_name(node)
        node.is_a?(Prism::SymbolNode) ? node.unescaped : literal_string(node)
      end

      def literal_string(node)
        node = unwrap_literal(node)
        node.unescaped if node.is_a?(Prism::StringNode)
      end

      def unwrap_literal(node)
        loop do
          if node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode) && node.body.body.one?
            node = node.body.body.first
          elsif node.is_a?(Prism::CallNode) && node.name == :freeze && node.arguments.nil? && node.block.nil? && node.receiver
            node = node.receiver
          else
            return node
          end
        end
      end

      def self_or_bare?(node)
        node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
      end

      def first_arg(node)
        node.arguments&.arguments&.first
      end
    end
  end
end
