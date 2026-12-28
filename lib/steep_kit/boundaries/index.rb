require_relative '../paths'
require_relative 'records'

module SteepKit
  module Boundaries
    # Which file owns each constant, derived from what files define rather than from autoload roots.
    class Index
      attr_reader :owners, :members, :errors

      def initialize(scans:, packages:, host:)
        @scans = scans
        @packages = packages
        @host = host
        @owners = {}
        @members = Hash.new { |hash, fqn| hash[fqn] = Set.new }
        @errors = []
        build
      end

      private

      def build
        claims = Hash.new { |hash, fqn| hash[fqn] = [] }
        @scans.each_value do |scan|
          canonical = owning?(scan.path) ? canonical_definition(scan) : nil
          claims[canonical.fqn] << scan.path if canonical
          scan.definitions.each { |definition| @members[definition.fqn] << scan.path }
        end
        claims.each { |fqn, paths| claim(fqn, paths.uniq) }
      end

      def claim(fqn, paths)
        @owners[fqn] = paths.first
        @errors << "#{fqn} has two owners: #{paths.join(', ')}" if paths.size > 1
      end

      # Only autoloadable Ruby files own constants; rake tasks, templates and scripts merely mention them.
      def owning?(path)
        File.extname(path) == '.rb' && (@packages.owner(path) != HOST || @host.any? { |directory| Paths.within?(path, directory) })
      end

      def canonical_definition(scan)
        base = squash(File.basename(scan.path, '.*'))
        directories = File.dirname(scan.path).split(File::SEPARATOR).reverse.map { |name| squash(name) }
        candidates = scan.definitions.select { |definition| squash(definition.fqn.split('::').last) == base }
        candidates.min_by.with_index { |definition, order| rank(definition.fqn, directories, order) }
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
