require_relative '../paths'
require_relative 'records'

module SteepKit
  module Boundaries
    # Which file owns each constant, derived from what files define rather than from autoload roots.
    class Index
      NAMESPACE_KINDS = %i[module class subclass].to_set.freeze
      SECONDARY_KINDS = %i[constant subclass].to_set.freeze

      attr_reader :owners, :errors

      def initialize(scans:, packages:, host:)
        @scans = scans
        @packages = packages
        @host = host
        @owners = {}
        @defined_in_file = {}
        @errors = []
        build
      end

      def defined_in(path)
        @defined_in_file[path]
      end

      private

      def build
        prefix_owner = {}
        wrapped_namespaces = Set.new
        canonical = collect_canonical(prefix_owner, wrapped_namespaces)
        canonical.each { |fqn, paths| claim(fqn, paths.uniq) }
        canonical_owners = @owners.keys.to_set
        secondary = collect_secondary(canonical_owners, prefix_owner, wrapped_namespaces)
        secondary.each { |fqn, paths| claim(fqn, paths.uniq) }
      end

      def collect_canonical(prefix_owner, wrapped_namespaces)
        claims = Hash.new { |hash, fqn| hash[fqn] = [] }
        @scans.each_value do |scan|
          record_file_definitions(scan, prefix_owner, wrapped_namespaces)
          next unless owning?(scan.path)

          chosen = canonical_definition(scan)
          claims[chosen.fqn] << scan.path if chosen
        end
        claims
      end

      def record_file_definitions(scan, prefix_owner, wrapped_namespaces)
        defined = Set.new
        scan.definitions.each do |definition|
          defined.add(definition.fqn)
          record_prefixes(definition, scan.path, prefix_owner, wrapped_namespaces)
        end
        @defined_in_file[scan.path] = defined unless defined.empty?
      end

      def record_prefixes(definition, path, prefix_owner, wrapped_namespaces)
        fqn = definition.fqn
        return unless fqn.include?('::')

        namespace_child = NAMESPACE_KINDS.include?(definition.kind)
        each_proper_prefix(fqn) do |prefix|
          prefix_owner[prefix] = prefix_owner.key?(prefix) && prefix_owner[prefix] != path ? :multiple : path
          wrapped_namespaces.add(prefix) if namespace_child
        end
      end

      def collect_secondary(canonical_owners, prefix_owner, wrapped_namespaces)
        claims = Hash.new { |hash, fqn| hash[fqn] = [] }
        @scans.each_value do |scan|
          next unless owning?(scan.path)

          scan.definitions.each do |definition|
            next unless secondary_ownable?(definition, scan.path, canonical_owners, prefix_owner, wrapped_namespaces)

            claims[definition.fqn] << scan.path
          end
        end
        claims
      end

      def secondary_ownable?(definition, path, canonical_owners, prefix_owner, wrapped_namespaces)
        fqn = definition.fqn
        return false if @owners.key?(fqn) || !ownable_definition?(definition)
        return true if SECONDARY_KINDS.include?(definition.kind)
        return false unless owned_ancestor?(fqn, canonical_owners)
        return false if prefix_owner[fqn] && prefix_owner[fqn] != path

        !(definition.kind == :module && wrapped_namespaces.include?(fqn))
      end

      def owned_ancestor?(fqn, canonical_owners)
        return false unless fqn.include?('::')

        each_proper_prefix(fqn) { |prefix| return true if canonical_owners.include?(prefix) }
        false
      end

      def each_proper_prefix(fqn)
        pos = 0
        while (idx = fqn.index('::', pos))
          yield fqn.byteslice(0, idx)
          pos = idx + 2
        end
      end

      def claim(fqn, paths)
        @owners[fqn] = paths.first
        return unless paths.size > 1

        count = paths.size == 2 ? 'two' : paths.size.to_s
        @errors << "#{fqn} has #{count} owners: #{paths.join(', ')}"
      end

      # Only autoloadable Ruby files own constants; rake tasks, templates and scripts merely mention them.
      def owning?(path)
        File.extname(path) == '.rb' && (@packages.owner(path) != HOST || @host.any? { |directory| Paths.within?(path, directory) })
      end

      def canonical_definition(scan)
        base = squash(File.basename(scan.path, '.*'))
        directories = File.dirname(scan.path).split(File::SEPARATOR).reverse.map { |name| squash(name) }
        candidates = scan.definitions.select { |definition| ownable_definition?(definition) && squash(definition.fqn.split('::').last) == base }
        candidates.min_by.with_index { |definition, order| rank(definition.fqn, directories, order) }
      end

      def ownable_definition?(definition)
        definition.kind != :constant_update && !definition.fqn.include?('#<')
      end

      def rank(fqn, directories, order)
        [-trailing_matches(fqn, directories), fqn.count(':'), order]
      end

      def trailing_matches(fqn, directories)
        namespace = fqn.split('::')[0...-1].reverse.map { |name| squash(name) }
        namespace.zip(directories).take_while { |name, directory| name == directory }.size
      end

      def squash(name)
        name.downcase.delete('_')
      end
    end
  end
end
