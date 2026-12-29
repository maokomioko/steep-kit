module SteepKit
  module Boundaries
    # Result of a boundary analysis: problems that stop judging, the references found, and the rules they break.
    # `files` are the scanned files; `left_out` are the matched files whose shebang names a foreign interpreter.
    class Analysis
      ATTRIBUTES = %i[errors violations references packages files left_out].freeze

      attr_reader(*ATTRIBUTES)

      def initialize(attributes)
        @errors = attributes.fetch(:errors)
        @violations = attributes.fetch(:violations)
        @references = attributes.fetch(:references)
        @packages = attributes.fetch(:packages)
        @files = attributes.fetch(:files)
        @left_out = attributes.fetch(:left_out)
        freeze
      end

      def ok?
        errors.empty? && violations.empty?
      end

      def cross_package_references
        references.select(&:cross_package?)
      end

      def ==(other)
        other.is_a?(self.class) && values == other.values
      end
      alias eql? ==

      def hash
        [self.class, values].hash
      end

      protected

      def values
        ATTRIBUTES.map { |name| public_send(name) }
      end
    end
  end
end
