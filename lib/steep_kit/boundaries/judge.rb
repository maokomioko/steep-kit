require_relative 'records'

module SteepKit
  module Boundaries
    # Turns a resolved reference into the boundary rules it breaks.
    class Judge
      def initialize(packages)
        @packages = packages
      end

      def call(reference)
        reasons = reference.cross_package? ? cross_package_reasons(reference) : same_package_reasons(reference)
        reasons.map do |reason|
          Violation.new(
            path: reference.path, line: reference.line, constant: reference.constant, kind: reference.kind,
            reason:, from: reference.from, to: reference.to, owner_path: reference.owner_path
          )
        end
      end

      private

      def cross_package_reasons(reference)
        return [:host] if reference.to == HOST

        found = []
        found << :not_visible unless @packages.visible?(reference.from, reference.to)
        found << :undeclared if reference.from != HOST && !@packages.dependency?(reference.from, reference.to)
        found << :private unless reference.public?
        found << :reopening if reference.kind == :definition
        found
      end

      def same_package_reasons(reference)
        reference.api_signature && !reference.public? && @packages.public?(reference.path) ? [:public_api_leak] : []
      end
    end
  end
end
