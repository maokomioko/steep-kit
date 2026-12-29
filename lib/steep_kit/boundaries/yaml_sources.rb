require_relative 'sources'

module SteepKit
  module Boundaries
    # Apply the source path and symlink checks separately for each YAML entry.
    # Neither Ruby exclusions nor shebang filtering apply to YAML.
    class YamlSources < Sources
      def initialize(root:, settings:, patterns:)
        super(root:, settings:)
        @patterns = patterns
      end

      private

      def classify(readable, real_root)
        readable.reject { |path| duplicate_link?(path, readable, real_root) }.freeze
      end

      attr_reader :patterns

      def label
        'boundaries.yaml_references'
      end

      def excluded?(_path)
        false
      end
    end
  end
end
