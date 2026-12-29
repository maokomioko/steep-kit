require_relative 'discovery'
require_relative 'yaml_scanner'

module SteepKit
  module Boundaries
    # The constant names written in the YAML files of `boundaries.yaml_references`. Each file is discovered and parsed
    # once, however many entries match it, with the keys of all of them; each entry then takes its own keys from the
    # result. `errors` are the problems the file text alone decides (discovery, syntax, malformed values, alias keys,
    # a configured key that appears nowhere); `names` carry the owner patterns of their key.
    class YamlReferences
      LABEL = 'boundaries.yaml_references'.freeze

      attr_reader :errors, :names

      def initialize(root:, entries:, exclude:)
        @root = root
        @entries = entries
        @exclude = exclude
        @errors = []
        @names = []
      end

      def call
        discovery = Discovery.new(root: @root, label: LABEL, exclude: @exclude)
        coverage = @entries.map { |entry| [entry, discovery.files(entry.files)] }
        reads = read(coverage)

        @errors = discovery.errors + reads.values.flat_map(&:errors) + unused_key_errors(
          coverage,
          reads,
          discovery
        )
        @names = coverage.flat_map { |entry, files| entry_names(entry, files, reads) }.uniq
        self
      end

      private

      def read(coverage)
        scanner = YamlScanner.new(root: @root)

        coverage.flat_map(&:last).uniq.sort.to_h do |path|
          [path, scanner.call(path, keys_of(path, coverage))]
        end
      end

      def keys_of(path, coverage)
        coverage.select { |_entry, files| files.include?(path) }.flat_map { |entry, _files| entry.keys.keys }.uniq
      end

      def entry_names(entry, files, reads)
        files.flat_map do |path|
          reads.fetch(path).names.select { |name| entry.keys.key?(name.key) }.map { |name| name.allowed_in(entry.keys.fetch(name.key)) }
        end
      end

      # Counts only the files that were read. Skipped when a file of the entry could not be read at all, or when its
      # patterns matched nothing: those errors already explain the gap. An entry whose files were all excluded reports
      # every key.
      def unused_key_errors(coverage, reads, discovery)
        coverage.flat_map do |entry, files|
          next [] if discovery.failed?(entry.files) || !discovery.matches?(entry.files) || files.any? { |path| reads.fetch(path).fatal? }

          seen = files.flat_map { |path| reads.fetch(path).seen.to_a }
          (entry.keys.keys - seen).map { |key| "#{LABEL} key #{key} never appears in #{entry.files.join(', ')} (fix the key or remove it)" }
        end
      end
    end
  end
end
