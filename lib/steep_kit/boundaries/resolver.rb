require_relative 'records'

module SteepKit
  module Boundaries
    # Maps a written constant name in a file to the file that owns it.
    class Resolver
      EMPTY = [].freeze

      def initialize(index)
        @index = index
        @owners = index.owners
      end

      # [fqn, owner_path] or nil when unresolved (gem, stdlib, local, dynamic).
      def resolve(reference, path)
        local = @index.defined_in(path)
        return unwrap(resolve_in_scope(nil, reference.names, reference.exclude, local)) if reference.absolute

        reference.scopes.each do |scope|
          found = resolve_in_scope(scope, reference.names, reference.exclude, local)
          return found unless found == :miss
        end
        unwrap(resolve_in_scope(nil, reference.names, reference.exclude, local))
      end

      # Owners in other files of the namespaces a header or constant-path write reopens or defines inside.
      def reopenings(definition, path)
        fqn = definition.fqn
        return EMPTY if fqn.include?('#<')

        if definition.written == 1
          owner = @owners[fqn]
          return owner && owner != path ? [[fqn, owner]] : EMPTY
        end

        parts = fqn.split('::')
        ((parts.size - definition.written + 1)..parts.size).filter_map do |size|
          candidate = parts.first(size).join('::')
          owner = @owners[candidate]
          [candidate, owner] if owner && owner != path
        end
      end

      private

      def resolve_in_scope(scope, segments, exclude, local)
        segments.size.downto(1) do |length|
          fqn = qualify(scope, segments, length)
          next if fqn == exclude

          owner = @owners[fqn]
          return [fqn, owner] if owner
          return nil if local&.include?(fqn)
        end
        :miss
      end

      def qualify(scope, segments, length)
        name = length == 1 ? segments[0] : segments[0, length].join('::')
        scope ? "#{scope}::#{name}" : name
      end

      def unwrap(result)
        result == :miss ? nil : result
      end
    end
  end
end
