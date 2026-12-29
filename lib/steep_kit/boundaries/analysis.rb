module SteepKit
  module Boundaries
    # Result of a boundary analysis: problems that stop judging, the references found, and the rules they break.
    class Analysis
      attr_reader :errors, :violations, :references, :packages, :files

      def initialize(errors:, violations:, references:, packages:, files:)
        @errors = errors
        @violations = violations
        @references = references
        @packages = packages
        @files = files
        freeze
      end

      def cross_package_references
        references.select(&:cross_package?)
      end

      def ==(other)
        other.is_a?(self.class) && [errors, violations, references, packages, files] == [other.errors, other.violations, other.references, other.packages, other.files]
      end
      alias eql? ==

      def hash
        [self.class, errors, violations, references, packages, files].hash
      end
    end
  end
end
