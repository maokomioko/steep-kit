require 'prism'
require_relative 'associations'

module SteepKit
  module Boundaries
    # Extracts Active Record association references (including `with_options`, `source:`, and `source_type:`).
    module AssociationReferences
      private

      def with_options_call?(node)
        return false unless node.name == :with_options && association_receiver?(node.receiver) && node.block.is_a?(Prism::BlockNode)

        node.arguments&.accept(self)
        @option_frames.push(receiver: block_param_name(node.block), options: effective_options(node))
        node.block.body&.accept(self)
        @option_frames.pop
        true
      end

      def block_param_name(block)
        params = block.parameters
        return nil unless params.is_a?(Prism::BlockParametersNode)

        requireds = params.parameters&.requireds
        requireds&.one? && requireds.first.is_a?(Prism::RequiredParameterNode) ? requireds.first.name : nil
      end

      def association(node)
        return unless association_receiver?(node.receiver)

        options = effective_options(node)
        return unless infer_association?(options)

        target = association_target(node, options)
        return unless target && !target.empty?

        name = @associations.class_name(node.name, target)
        reference(:association, name.split('::'), false, node) if name
      end

      def association_receiver?(receiver)
        return true if receiver.nil? || receiver.is_a?(Prism::SelfNode)

        receiver.is_a?(Prism::LocalVariableReadNode) && @option_frames.any? { |frame| frame[:receiver] == receiver.name }
      end

      def effective_options(node)
        receiver = node.receiver.is_a?(Prism::LocalVariableReadNode) ? node.receiver.name : nil
        inherited = @option_frames.select { |frame| frame[:receiver] == receiver }.flat_map { |frame| frame[:options] }

        inherited + hash_options(node)
      end

      def infer_association?(options)
        options.none? do |option|
          explicit_type_option?(option) || (option?(option, 'polymorphic') && option.value.is_a?(Prism::TrueNode))
        end
      end

      def explicit_type_option?(option)
        (option?(option, 'class_name') || option?(option, 'source_type')) && !option.value.is_a?(Prism::NilNode)
      end

      def association_target(node, options)
        if options.any? { |option| option?(option, 'through') } && (source = options.reverse_each.find { |option| option?(option, 'source') })
          return literal_name(source.value)
        end

        literal_name(first_arg(node))
      end

      def hash_options(node)
        args = node.arguments&.arguments
        return [] unless args

        args.each_with_object([]) do |argument, list|
          list.concat(argument.elements) if argument.is_a?(Prism::KeywordHashNode) || argument.is_a?(Prism::HashNode)
        end
      end
    end
  end
end
