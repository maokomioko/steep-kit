require 'pathname'
require 'yaml'
require_relative '../paths'
require_relative 'cycles'
require_relative 'packages'

module SteepKit
  module Boundaries
    # Discovers packages and reads their `package.yml` manifests; every problem becomes an error string.
    class Manifests
      KEYS = %w[dependencies visible_to].freeze

      attr_reader :errors

      def initialize(root:, settings:)
        @root = root
        @real_root = root.realpath
        @settings = settings
        @errors = []
      end

      def call
        names = discover
        manifests = names.to_h { |name| [name, read(name)] }
        dependencies = manifests.transform_values { |manifest| manifest[:dependencies] }
        visible_to = manifests.transform_values { |manifest| manifest[:visible_to] }.compact

        check_graph(names, dependencies, visible_to)

        Packages.new(dependencies:, visible_to:, public_path: @settings.public_path)
      end

      private

      def discover
        @settings.packages.flat_map { |pattern| expand(pattern) }.uniq.sort
      end

      def expand(pattern)
        matches = Dir.glob(pattern, base: @root.to_s).select { |match| @root.join(match).directory? }
        @errors << "boundaries.packages #{pattern} matches no directory" if matches.empty?

        matches.filter_map { |match| discovered_package(pattern, Pathname(match).cleanpath.to_s) }
      end

      def discovered_package(pattern, name)
        return root_package_error(pattern) if name == HOST
        return name if Paths.within?(@root.join(name).realpath, @real_root)

        @errors << "boundaries.packages #{name} resolves outside the repository root"
        nil
      rescue SystemCallError => e
        @errors << "boundaries.packages #{name} cannot be read: #{e.message}"
        nil
      end

      def root_package_error(pattern)
        @errors << "boundaries.packages #{pattern} matches the repository root (.), which is the host"
        nil
      end

      def read(name)
        file = "#{name}/package.yml"
        document = load_document(file)
        return { dependencies: [] } unless document

        unknown = document.keys - KEYS
        @errors << "#{file}: unknown keys: #{unknown.join(', ')} (only #{KEYS.join(' and ')} are supported)" if unknown.any?

        {
          dependencies: entries(file, document, 'dependencies', required: true),
          visible_to: entries(file, document, 'visible_to', required: false)
        }
      end

      def load_document(file)
        path = @root.join(file)
        return error_for(file, 'package.yml is missing') unless path.file?
        return error_for(file, 'resolves outside the repository root') unless Paths.within?(path.realpath, @real_root)

        text = File.read(path, encoding: 'bom|utf-8')
        duplicate_keys(file, Psych.parse(text, filename: file))

        document = YAML.safe_load(text, filename: file)
        return document if document.is_a?(Hash)

        error_for(file, 'manifest must be a mapping')
      rescue Psych::Exception => e
        error_for(file, "invalid YAML: #{e.message.delete_prefix("(#{file}): ")}")
      rescue SystemCallError, EncodingError => e
        error_for(file, "cannot be read: #{e.message}")
      end

      # A repeated top-level key would silently keep its last value; `<<` may repeat.
      def duplicate_keys(file, document)
        root = document.root if document
        return unless root.is_a?(Psych::Nodes::Mapping)

        seen = Set.new

        root.children.each_slice(2).map(&:first).grep(Psych::Nodes::Scalar).each do |key|
          next if key.value == '<<' || seen.add?(key.value)

          @errors << "#{file}:#{key.start_line + 1}: duplicate key #{key.value}"
        end
      end

      def error_for(file, message)
        @errors << "#{file}: #{message}"
        nil
      end

      def entries(file, document, key, required:)
        unless document.key?(key)
          error_for(file, "missing #{key}") if required
          return required ? [] : nil
        end

        values = document[key]
        return not_an_array(file, key, required) unless values.is_a?(Array)

        list = values.filter_map { |value| entry(file, key, value) }
        duplicates(file, key, list)

        # A malformed optional list is dropped, not read as `[]`, so it cannot make dependencies look inert.
        list.size == values.size || required ? list.uniq : nil
      end

      def not_an_array(file, key, required)
        error_for(file, "#{key} must be an array")
        required ? [] : nil
      end

      def entry(file, key, value)
        return value if value.is_a?(String) && !value.empty?

        error_for(file, "#{key} entries must be non-empty strings")
      end

      def duplicates(file, key, list)
        list.tally.each { |value, count| error_for(file, "#{key} lists #{value} more than once") if count > 1 }
      end

      def check_graph(names, dependencies, visible_to)
        discovered = names.to_set

        dependencies.each do |name, list|
          list.each { |dependency| check_dependency(name, dependency, discovered, visible_to) }
        end
        visible_to.each { |name, list| check_visibility(name, list, discovered) }

        edges = dependencies.to_h { |name, list| [name, list.select { |dependency| discovered.include?(dependency) && dependency != name }] }
        Cycles.new(edges).call.each { |cycle| @errors << "dependency cycle: #{cycle}" }
      end

      def check_dependency(name, dependency, discovered, visible_to)
        file = "#{name}/package.yml"
        return error_for(file, 'packages cannot depend on the host (.)') if dependency == HOST
        return error_for(file, "#{name} cannot depend on itself") if dependency == name
        return error_for(file, "dependency #{dependency} is not a discovered package") unless discovered.include?(dependency)

        allowed = visible_to[dependency]
        return if allowed.nil? || allowed.include?(name)

        error_for(file, "dependency #{dependency} is not visible to #{name}: add #{name} to #{dependency}'s visible_to or drop the dependency")
      end

      def check_visibility(name, list, discovered)
        list.each do |entry|
          next if entry == HOST || discovered.include?(entry)

          error_for("#{name}/package.yml", "visible_to entry #{entry} is not a discovered package")
        end
      end
    end
  end
end
