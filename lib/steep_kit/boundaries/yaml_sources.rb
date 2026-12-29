require_relative 'sources'

module SteepKit
  module Boundaries
    # The YAML files one `boundaries.yaml_references` entry reads: the same safety checks as sources, no exclusions and
    # no classification, so every matched file is parsed as YAML once, under its real path when that is matched too.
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
