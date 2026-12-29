require_relative 'records'

module SteepKit
  module Boundaries
    # Package names (root-relative directories) with their declared dependencies and visibility, plus file membership.
    class Packages
      EMPTY = Set.new.freeze

      attr_reader :names

      def initialize(dependencies:, visible_to:, public_path:)
        @dependencies = dependencies.transform_values(&:to_set)
        @visible_to = visible_to.transform_values(&:to_set)
        @names = dependencies.keys.sort.freeze
        @matchers = @names.sort_by { |name| -name.length }.map { |name| [name, "#{name}#{File::SEPARATOR}".freeze] }.freeze
        @public_prefixes = @names.to_h { |name| [name, "#{name}/#{public_path}".freeze] }
        @public_seps = @names.to_h { |name| [name, "#{name}/#{public_path}#{File::SEPARATOR}".freeze] }
        @owners = {}
      end

      def owner(path)
        @owners[path] ||= begin
          found = @matchers.find { |name, prefix| path == name || path.start_with?(prefix) }
          found ? found.first : HOST
        end
      end

      def public?(path)
        package = owner(path)
        package != HOST && (path == @public_prefixes[package] || path.start_with?(@public_seps[package]))
      end

      def dependency?(from, to)
        @dependencies.fetch(from, EMPTY).include?(to)
      end

      def visible?(from, to)
        allowed = @visible_to[to]
        allowed.nil? || allowed.include?(from)
      end
    end
  end
end
