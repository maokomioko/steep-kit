require_relative 'records'
require_relative 'require_resolver'
require_relative 'resolver'

module SteepKit
  module Boundaries
    # Resolves what the scans and the YAML names mention to the files that own it, as one sorted list.
    class References
      def initialize(root:, settings:, packages:, index:)
        @packages = packages
        @index = index
        @resolver = Resolver.new(index)
        @requires = RequireResolver.new(
          root:,
          packages:,
          host: settings.host,
          public_path: settings.public_path
        )
      end

      # The YAML names nothing owns are kept so the judge reports them.
      def call(scans, yaml_names)
        found = scans.each_value.flat_map { |scan| file_references(scan) } + yaml_references(yaml_names)
        found.uniq.sort_by.with_index { |reference, order| [*reference.sort_key, order] }
      end

      private

      # Each name is looked up exactly: a name is owned or it is not, whatever a prefix of it owns.
      def yaml_references(names)
        names.map do |name|
          resolved(
            name.path,
            name.line,
            :yaml,
            [name.name, @index.owners[name.name]],
            key: name.key,
            allowed: name.allowed
          )
        end
      end

      def file_references(scan)
        name_references(scan) + reopened_references(scan) + require_references(scan)
      end

      def name_references(scan)
        scan.references.filter_map do |reference|
          target = @resolver.resolve(reference, scan.path)
          next unless target

          resolved(
            scan.path,
            reference.line,
            reference.kind,
            target,
            api_signature: reference.api_signature
          )
        end
      end

      def reopened_references(scan)
        scan.definitions.flat_map do |definition|
          @resolver.reopenings(definition, scan.path).map do |target|
            kind = definition.nests_in?(target.first) ? :nesting : :definition

            resolved(scan.path, definition.line, kind, target)
          end
        end
      end

      def require_references(scan)
        scan.requires.flat_map do |requirement|
          @requires.call(scan.path, requirement).map do |target|
            resolved(scan.path, requirement[:line], :require, [target, target])
          end
        end
      end

      def resolved(path, line, kind, target, **attributes)
        fqn, owner = target

        ResolvedReference.new(
          {
            path:,
            line:,
            constant: fqn,
            kind:,
            from: @packages.owner(path),
            to: owner && @packages.owner(owner),
            owner_path: owner,
            public_api: !owner.nil? && @packages.public?(owner)
          }.merge(attributes)
        )
      end
    end
  end
end
