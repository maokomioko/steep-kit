require 'pathname'
require_relative 'analysis'
require_relative 'associations'
require_relative 'index'
require_relative 'judge'
require_relative 'manifests'
require_relative 'resolver'
require_relative 'scanner'
require_relative '../paths'
require_relative 'sources'
require_relative 'yaml_scanner'
require_relative 'yaml_sources'

module SteepKit
  module Boundaries
    # Runs the whole pipeline: manifests, sources, scan, index, resolve, judge.
    class Analyzer
      def initialize(root:, settings:)
        @root = Pathname(root)
        @real_root = @root.realpath
        @settings = settings
        @errors = []
      end

      def call
        packages = load_packages
        files = load_files
        associations = Associations.new(root: @root, inflections: @settings.inflections)
        scans = scan(files, associations, packages)
        index = Index.new(scans:, packages:, host: @settings.host)
        yaml = load_yaml_references

        @errors.concat(
          index.errors,
          associations.errors,
          inflection_errors,
          coverage_errors(packages, files)
        )

        build(packages, files, scans, index, yaml)
      end

      private

      def load_packages
        manifests = Manifests.new(root: @root, settings: @settings)
        packages = manifests.call

        @errors.concat(manifests.errors)
        packages
      end

      def load_files
        sources = Sources.new(root: @root, settings: @settings)
        files = sources.files

        @errors.concat(sources.errors)
        files
      end

      # path => [[line, name], ...] for every YAML file an entry matches; the errors of discovery and parsing are kept.
      def load_yaml_references
        scanner = YamlScanner.new(root: @root)
        found = Hash.new { |hash, path| hash[path] = [] }

        @settings.yaml_references.each do |entry|
          sources = YamlSources.new(root: @root, settings: @settings, patterns: entry.files)
          sources.files.each { |path| found[path].concat(yaml_names(scanner, path, entry.keys)) }
          @errors.concat(sources.errors)
        end

        @errors.uniq!
        found.transform_values(&:uniq)
      end

      def yaml_names(scanner, path, keys)
        names, errors = scanner.call(path, keys)
        @errors.concat(errors)
        names
      end

      # Compact headers are anchored on names other files define, so files that needed one are scanned again until
      # no new name appears; the result then does not depend on the order of the files.
      def scan(files, associations, packages)
        scanner = Scanner.new(root: @root, associations:, packages:)
        scans = files.each_with_object({}) do |path, found|
          scan, errors = scanner.call(path)
          @errors.concat(errors)
          found[path] = scan if scan
        end

        converge(scanner, scans)
        converge(scanner, scans) if scanner.seed_unanchored?(scans)
        scans
      end

      def converge(scanner, scans)
        deferred = scanner.deferred_paths
        return if deferred.empty?

        loop do
          size = scanner.known_size
          deferred.each { |path| scans[path] = scanner.rescan(path) }
          break if scanner.known_size == size
        end
      end

      # A package or host directory no scanned file lies under is unguarded: a likely typo or uncovered source glob.
      def coverage_errors(packages, files)
        owned = files.to_set { |path| packages.owner(path) }
        missing = packages.names.reject { |name| owned.include?(name) }
        empty = files.empty? ? ['boundaries.sources matched no files'] : []

        empty + missing.map { |name| "package #{name} has no scanned files; check boundaries.sources" } + host_errors
      end

      # Every listed host entry must be a directory; the default `app` and `lib` may be absent while another exists.
      def host_errors
        missing = @settings.host.reject { |directory| @root.join(directory).directory? }
        missing -= Settings::DEFAULT_BOUNDARIES_HOST if missing.size < @settings.host.size
        missing.map { |directory| "boundaries.host #{directory} matches no directory (globs are not supported)" }
      end

      def inflection_errors
        path = @settings.inflections
        return [] unless path

        full = @root.join(path)
        return ["boundaries.inflections does not exist: #{path}"] unless full.file?
        return ["boundaries.inflections resolves outside the repository root: #{path}"] unless Paths.within?(full.realpath, @real_root)

        []
      rescue SystemCallError => e
        ["boundaries.inflections cannot be read: #{path} (#{e.message})"]
      end

      def build(packages, files, scans, index, yaml)
        references = @errors.empty? ? resolve(scans, packages, index, yaml) : []
        judge = Judge.new(packages)
        violations = references.flat_map { |reference| judge.call(reference) }.uniq(&:dedupe_key)

        Analysis.new(
          errors: @errors.freeze,
          violations: violations.freeze,
          references: references.freeze,
          packages:,
          files:
        )
      end

      def resolve(scans, packages, index, yaml)
        @packages = packages

        resolver = Resolver.new(index)
        scans.each_value.flat_map { |scan| file_references(scan, resolver) } + yaml_references(yaml, resolver)
      end

      def yaml_references(yaml, resolver)
        yaml.sort.flat_map do |path, names|
          names.sort.filter_map do |line, name|
            reference = NameReference.new(
              kind: :yaml,
              names: name.split('::'),
              absolute: true,
              scopes: [],
              line:
            )
            target = resolver.resolve(reference, path)

            resolved(path, line, :yaml, target) if target
          end
        end
      end

      def file_references(scan, resolver)
        found = name_references(scan, resolver) + reopened_references(scan, resolver) + require_references(scan)

        found.uniq!
        found.sort_by!(&:sort_key)
        found
      end

      def name_references(scan, resolver)
        scan.references.filter_map do |reference|
          target = resolver.resolve(reference, scan.path)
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

      def reopened_references(scan, resolver)
        scan.definitions.flat_map do |definition|
          resolver.reopenings(definition, scan.path).map do |target|
            kind = definition.nests_in?(target.first) ? :nesting : :definition

            resolved(scan.path, definition.line, kind, target)
          end
        end
      end

      def require_references(scan)
        scan.requires.filter_map do |req|
          target = resolve_require_path(scan.path, req)
          resolved(scan.path, req[:line], :require, [target, target]) if target
        end
      end

      def resolve_require_path(path, req)
        clean = clean_require_target(path, req)
        return nil unless clean

        candidate = existing_repo_file(clean)
        return nil unless candidate
        return candidate if req[:kind] == :require_relative

        candidate if @packages.owner(candidate) != HOST || @settings.host.any? { |dir| Paths.within?(candidate, dir) }
      end

      def clean_require_target(path, req)
        target = req[:target]

        if req[:kind] == :require_relative
          clean = Pathname(path).dirname.join(target).cleanpath.to_s
        else
          return nil if target.start_with?(File::SEPARATOR, '.') || target.split(File::SEPARATOR).include?('..')

          clean = Pathname(target).cleanpath.to_s
        end

        clean unless clean == '.' || clean == '..' || clean.start_with?("..#{File::SEPARATOR}", File::SEPARATOR)
      end

      def existing_repo_file(clean)
        candidates = clean.end_with?('.rb') ? [clean] : [clean, "#{clean}.rb"]

        candidates.find do |candidate|
          full = @root.join(candidate)
          full.file? && Paths.within?(full.realpath, @real_root)
        rescue SystemCallError
          false
        end
      end

      def resolved(path, line, kind, target, api_signature: false)
        fqn, owner = target

        ResolvedReference.new(
          {
            path:,
            line:,
            constant: fqn,
            kind:,
            from: @packages.owner(path),
            to: @packages.owner(owner),
            owner_path: owner,
            public_api: @packages.public?(owner),
            api_signature:
          }
        )
      end
    end
  end
end
