require_relative 'records'

module SteepKit
  module Boundaries
    # Turns a resolved cross-file reference into the rules it breaks.
    class Judge
      def initialize(packages)
        @packages = packages
      end

      def call(reference)
        return [] unless reference.cross_package?

        reasons(reference).map do |reason|
          Violation.new(
            path: reference.path, line: reference.line, constant: reference.constant, kind: reference.kind,
            reason:, from: reference.from, to: reference.to, owner_path: reference.owner_path
          )
        end
      end

      private

      def reasons(reference)
        return [:host] if reference.to == HOST

        found = []
        found << :not_visible unless @packages.visible?(reference.from, reference.to)
        found << :undeclared if reference.from != HOST && !@packages.dependency?(reference.from, reference.to)
        found << :private unless reference.public?
        found
      end
    end
  end
end
