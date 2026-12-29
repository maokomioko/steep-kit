require_relative '../path_patterns'
require_relative 'records'

module SteepKit
  module Boundaries
    # Turns a resolved reference into the boundary rules it breaks.
    class Judge
      def initialize(packages)
        @packages = packages
      end

      def call(reference)
        return [Violation.new(reference:, reason: :unknown_name)] if reference.unowned?

        reasons = layer_reasons(reference) + package_reasons(reference)
        reasons.map { |reason| Violation.new(reference:, reason:) }
      end

      private

      def package_reasons(reference)
        reference.cross_package? ? cross_package_reasons(reference) : same_package_reasons(reference)
      end

      # A YAML name must be defined where its key says (`allowed` is nil for every other reference).
      def layer_reasons(reference)
        allowed = reference.allowed
        return [] if allowed.nil? || allowed.any? { |pattern| PathPatterns.matches?(reference.owner_path, pattern) }

        [:wrong_owner]
      end

      def cross_package_reasons(reference)
        return [:host] if reference.to == HOST

        found = []

        found << :not_visible unless @packages.visible?(reference.from, reference.to)
        found << :undeclared if reference.from != HOST && !@packages.dependency?(reference.from, reference.to)
        found << :private unless reference.public?
        found << :reopening if reference.reopening?

        found
      end

      def same_package_reasons(reference)
        reference.api_signature && !reference.public? && @packages.public?(reference.path) ? [:public_api_leak] : []
      end
    end
  end
end
