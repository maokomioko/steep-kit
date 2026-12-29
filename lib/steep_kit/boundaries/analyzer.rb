require 'pathname'
require_relative 'analysis'
require_relative 'associations'
require_relative 'coverage'
require_relative 'discovery'
require_relative 'file_kinds'
require_relative 'index'
require_relative 'judge'
require_relative 'manifests'
require_relative 'references'
require_relative 'scanner'
require_relative 'sources'
require_relative 'stray_manifests'
require_relative 'yaml_references'

module SteepKit
  module Boundaries
    # Runs the whole pipeline: manifests, sources, scan, index, resolve, judge.
    class Analyzer
      def initialize(root:, settings:)
        @root = Pathname(root)
        @settings = settings
        @kinds = FileKinds.new(ruby_extensions: settings.ruby_extensions)
        @errors = []
      end

      def call
        packages = load_packages
        sources = load_sources
        files = sources.files
        associations = Associations.new(root: @root, inflections: @settings.inflections)

        associations.prepare

        scans = scan(files, associations, packages)
        index = Index.new(scans:, packages:, host: @settings.host)
        yaml = load_yaml

        @errors.concat(
          index.errors,
          associations.errors,
          coverage_errors(packages, sources)
        )

        build(packages, sources, scans, index, yaml)
      end

      private

      def load_packages
        manifests = Manifests.new(root: @root, settings: @settings)
        packages = manifests.call

        @errors.concat(manifests.errors)
        packages
      end

      def load_yaml
        yaml = YamlReferences.new(
          root: @root,
          entries: @settings.yaml_references,
          exclude: @settings.exclude
        ).call

        @errors.concat(yaml.errors)
        yaml
      end

      def load_sources
        sources = Sources.new(root: @root, settings: @settings, kinds: @kinds).call

        @errors.concat(sources.errors)
        sources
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

      def coverage_errors(packages, sources)
        coverage = Coverage.new(
          root: @root,
          settings: @settings,
          packages:,
          sources:,
          kinds: @kinds
        )

        coverage.errors + StrayManifests.new(root: @root, packages:, sources:).errors
      end

      def build(packages, sources, scans, index, yaml)
        judged = @errors.empty? ? resolve(scans, packages, index, yaml) : []
        judge = Judge.new(packages)
        violations = judged.flat_map { |reference| judge.call(reference) }.uniq(&:dedupe_key)

        Analysis.new(
          {
            errors: @errors.freeze,
            violations: violations.freeze,
            references: judged.reject(&:unowned?).freeze,
            packages:,
            files: sources.files,
            left_out: sources.left_out
          }
        )
      end

      def resolve(scans, packages, index, yaml)
        References.new(root: @root, settings: @settings, packages:, index:).call(scans, yaml.names)
      end
    end
  end
end
