require 'prism'

module SteepKit
  module Boundaries
    # Singleton definitions on a constant (`def Widget.name`, `class << Widget`) reopen it like a constant-path write;
    # `def self.name`, `class << self` and any other receiver do not.
    module SingletonReferences
      def visit_def_node(node)
        receiver = unparenthesized(node.receiver)
        return super unless constant_receiver?(receiver)

        visit_reopened(receiver)
        node.parameters&.accept(self)
        node.body&.accept(self)
      end

      private

      def unparenthesized(node)
        loop do
          inner = node.is_a?(Prism::ParenthesesNode) ? node.body : node
          inner = inner.body.first if inner.is_a?(Prism::StatementsNode)
          return node if inner.nil? || inner.equal?(node)

          node = inner
        end
      end

      def constant_receiver?(node)
        node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
      end

      # A constant named as the receiver is reopened; any other expression is visited.
      def visit_reopened(node)
        segments, absolute = path_of(node) if constant_receiver?(node)
        return node.accept(self) unless segments

        reference(:definition, segments, absolute, node)
      end
    end
  end
end
