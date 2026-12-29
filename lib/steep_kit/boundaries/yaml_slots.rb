require 'psych'
require_relative '../conventions'
require_relative 'records'

module SteepKit
  module Boundaries
    # Walks the mappings of a parsed YAML stream and reads the constant names written under the configured keys. A slot
    # is a pair whose key is a configured key, plain or quoted, with or without a leading colon (`job:`, `"job":`,
    # `:job:`). Aliases are not followed, so an alias value or key is an error: the name or the key would be hidden.
    class YamlSlots
      # What one file holds: the names written, the configured keys that have a slot, and the errors.
      class Read
        attr_reader :names, :seen, :errors

        # `fatal` is true when the file could not be read at all (syntax, encoding, I/O), as opposed to slot errors.
        def initialize(names: [], seen: Set.new, errors: [], fatal: false)
          @names = names.freeze
          @seen = seen.freeze
          @errors = errors.freeze
          @fatal = fatal
          freeze
        end

        def fatal?
          @fatal
        end
      end

      def initialize(path:, keys:)
        @path = path
        @keys = keys.to_set
        @names = []
        @seen = Set.new
        @errors = []
      end

      def call(stream)
        visit(stream)
        Read.new(names: @names.uniq, seen: @seen, errors: sorted_errors)
      end

      private

      def visit(node)
        pairs(node) if node.is_a?(Psych::Nodes::Mapping)
        node.children&.each { |child| visit(child) }
      end

      def pairs(mapping)
        mapping.children.each_slice(2) do |key, value|
          if key.is_a?(Psych::Nodes::Alias)
            error(key, 'an alias used as a mapping key could hide a configured key (write the key out)')
          elsif (name = slot_key(key))
            @seen << name
            slot(name, value)
          end
        end
      end

      def slot_key(node)
        return unless node.is_a?(Psych::Nodes::Scalar)

        name = node.value.delete_prefix(':')
        name if @keys.include?(name)
      end

      def slot(key, value)
        items = value.is_a?(Psych::Nodes::Sequence) ? value.children : [value]
        items.each { |item| item(key, item) }
      end

      def item(key, node)
        case node
        when Psych::Nodes::Scalar then scalar(key, node)
        when Psych::Nodes::Mapping then error(node, "#{key}: a mapping is not a constant path")
        when Psych::Nodes::Alias then error(node, "#{key}: an alias is not followed (write the constant path here)")
        else error(node, "#{key}: a nested list is not a constant path")
        end
      end

      def scalar(key, node)
        text = node.value
        return error(node, "#{key}: #{text.inspect} is not a constant path (write it as Billing::Invoice)") unless name?(node)

        name = text.delete_prefix('::')

        @names << YamlName.new(path: @path, line: node.start_line + 1, name:, key:)
      end

      def name?(node)
        node.value.match?(Conventions::CONSTANT_PATH) && !block_scalar?(node)
      end

      def block_scalar?(node)
        [Psych::Nodes::Scalar::LITERAL, Psych::Nodes::Scalar::FOLDED].include?(node.style)
      end

      def error(node, message)
        @errors << [node.start_line + 1, "#{@path}:#{node.start_line + 1}: #{message}"]
      end

      # In document order; errors of one line keep the order they were found in.
      def sorted_errors
        @errors.sort_by.with_index { |(line, _message), order| [line, order] }.map(&:last)
      end
    end
  end
end
