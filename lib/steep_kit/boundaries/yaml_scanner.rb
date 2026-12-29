require 'psych'

module SteepKit
  module Boundaries
    # Reads constant names from the values of chosen mapping keys in a YAML file: no ERB, no object loading, and
    # aliases are not followed.
    class YamlScanner
      CONSTANT_PATH = /\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/

      def initialize(root:)
        @root = root
        @streams = {}
      end

      # [[[line, name], ...], []] or [[], errors]
      def call(path, keys)
        stream = @streams[path] ||= parse(path)
        return [[], stream] if stream.is_a?(Array)

        found = []
        visit(stream, keys.to_set, found)
        [found.uniq, []]
      end

      private

      def parse(path)
        source = @root.join(path).read(encoding: 'UTF-8')
        return ["#{path}: invalid UTF-8"] unless source.valid_encoding?

        Psych.parse_stream(source)
      rescue Psych::SyntaxError => e
        ["#{path}:#{e.line}: syntax error: #{e.problem}"]
      rescue SystemCallError, EncodingError => e
        ["#{path}: cannot read: #{e.message}"]
      end

      def visit(node, keys, found)
        mapping_pairs(node, keys, found) if node.is_a?(Psych::Nodes::Mapping)
        node.children&.each { |child| visit(child, keys, found) }
      end

      def mapping_pairs(mapping, keys, found)
        mapping.children.each_slice(2) do |key, value|
          next unless key.is_a?(Psych::Nodes::Scalar) && keys.include?(key.value)

          names(value).each { |scalar| found << [scalar.start_line + 1, scalar.value.delete_prefix('::')] }
        end
      end

      def names(value)
        scalars = value.is_a?(Psych::Nodes::Sequence) ? value.children : [value]
        scalars.select { |node| node.is_a?(Psych::Nodes::Scalar) && node.value.match?(CONSTANT_PATH) }
      end
    end
  end
end
