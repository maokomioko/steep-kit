module SteepKit
  module Boundaries
    # Result of a boundary analysis: problems that stop judging, the references found, and the rules they break.
    Analysis = Data.define(:errors, :violations, :references, :packages, :files) do
      def cross_package_references
        references.select(&:cross_package?)
      end
    end
  end
end
