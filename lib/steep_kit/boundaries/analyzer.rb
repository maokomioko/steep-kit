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

module SteepKit
  module Boundaries
    # Runs the whole pipeline: manifests, sources, scan, index, resolve, judge.
    class Analyzer
      def initialize(root:, settings:)
        @root = Pathname(root)
        @settings = settings
        @errors = []
      end

      def call
        manifests = Manifests.new(root: @root, settings: @settings)
        packages = manifests.call
        associations = Associations.new(root: @root, inflections: @settings.inflections)
        sources = Sources.new(root: @root, settings: @settings)
        files = sources.files
        scans = scan(files, associations)
        index = Index.new(scans:, packages:, host: @settings.host)
        @errors.unshift(*manifests.errors).push(*sources.errors, *index.errors, *associations.errors, *inflection_errors, *coverage_errors(packages, files))
        build(packages, files, scans, index)
      end

      private

      # Compact headers are anchored on names other files define, so files that needed one are scanned again until
      # no new name appears; the result then does not depend on the order of the files.
      def scan(files, associations)
        scanner = Scanner.new(root: @root, associations:)
        scans = files.each_with_object({}) do |path, found|
          scan, errors = scanner.call(path)
          @errors.concat(errors)
          found[path] = scan if scan
        end
        loop do
          size = scanner.known_size
          scanner.deferred.to_a.each { |path| scans[path] = scanner.call(path).first }
          break if scanner.known_size == size
        end
        scans
      end

      # A package or host directory no scanned file lies under is unguarded: a likely typo or uncovered source glob.
      def coverage_errors(packages, files)
        missing = packages.names.reject { |name| files.any? { |path| Paths.within?(path, name) } }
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
        path && !@root.join(path).file? ? ["boundaries.inflections does not exist: #{path}"] : []
      end

      def build(packages, files, scans, index)
        references = @errors.empty? ? resolve(scans, packages, index) : []
        judge = Judge.new(packages)
        violations = references.flat_map { |reference| judge.call(reference) }.uniq { |v| [v.path, v.line, v.constant, v.reason] }
        Analysis.new(
          errors: @errors.freeze, violations: violations.freeze, references: references.freeze,
          packages:, files:
        )
      end

      def resolve(scans, packages, index)
        resolver = Resolver.new(index)
        found = scans.each_value.flat_map { |scan| references_of(scan, resolver) }
        found.filter_map { |path, line, kind, target| resolved(packages, path, line, kind, target) }.uniq
          .sort_by { |reference| [reference.path, reference.line, reference.constant, reference.kind.to_s] }
      end

      def references_of(scan, resolver)
        names = scan.references.filter_map do |reference|
          target = resolver.resolve(reference, scan.path)
          [scan.path, reference.line, reference.kind, target] if target
        end
        reopened = scan.definitions.flat_map do |definition|
          resolver.reopenings(definition, scan.path).map { |target| [scan.path, definition.line, :definition, target] }
        end
        names + reopened
      end

      def resolved(packages, path, line, kind, target)
        fqn, owner = target
        ResolvedReference.new(
          path:, line:, constant: fqn, kind:, from: packages.owner(path), to: packages.owner(owner),
          owner_path: owner, public_api: packages.public?(owner)
        )
      end
    end
  end
end
