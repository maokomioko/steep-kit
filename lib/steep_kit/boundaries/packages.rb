require_relative '../paths'
require_relative 'records'

module SteepKit
  module Boundaries
    # Package names (root-relative directories) with their declared dependencies and visibility, plus file membership.
    class Packages
      attr_reader :names

      def initialize(dependencies:, visible_to:, public_path:)
        @dependencies = dependencies
        @visible_to = visible_to
        @public_path = public_path
        @names = dependencies.keys.sort.freeze
        @by_length = @names.sort_by { |name| -name.length }.freeze
        @owners = {}
      end

      def owner(path)
        @owners[path] ||= @by_length.find { |name| Paths.within?(path, name) } || HOST
      end

      def public?(path)
        package = owner(path)
        package != HOST && Paths.within?(path, "#{package}/#{@public_path}")
      end

      def dependency?(from, to)
        @dependencies.fetch(from, []).include?(to)
      end

      def visible?(from, to)
        allowed = @visible_to[to]
        allowed.nil? || allowed.include?(from)
      end
    end
  end
end
