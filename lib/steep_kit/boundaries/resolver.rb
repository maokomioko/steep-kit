require_relative 'records'

module SteepKit
  module Boundaries
    # Maps a written constant name in a file to the file that owns it.
    class Resolver
      def initialize(index)
        @owners = index.owners
        @members = index.members
      end

      # [fqn, owner_path] or nil when unresolved (gem, stdlib, local, dynamic).
      def resolve(reference, path)
        names(reference.names).each do |name|
          scopes(reference).each do |scope|
            fqn = scope ? "#{scope}::#{name}" : name
            return [fqn, @owners[fqn]] if @owners.key?(fqn)
            return nil if @members.key?(fqn) && @members[fqn].include?(path)
          end
        end
        nil
      end

      # Owners in other files of the namespaces a header or constant-path write reopens or defines inside.
      def reopenings(definition, path)
        parts = definition.fqn.split('::')
        ((parts.size - definition.written + 1)..parts.size).filter_map do |size|
          fqn = parts.first(size).join('::')
          owner = @owners[fqn]
          [fqn, owner] if owner && owner != path
        end
      end

      private

      def names(segments)
        Array.new(segments.size) { |index| segments.first(segments.size - index).join('::') }
      end

      def scopes(reference)
        reference.absolute ? [nil] : [*reference.scopes, nil]
      end
    end
  end
end
