require 'pathname'
require_relative '../error'
require_relative '../settings/section'

module SteepKit
  module Settings
    DEFAULT_BOUNDARIES_HOST = %w[app lib].freeze

    # One `boundaries.yaml_references` entry: the YAML files to read and the mapping keys whose values name constants.
    class YamlReference
      attr_reader :files, :keys

      def initialize(files:, keys:)
        @files = files
        @keys = keys
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [files, keys] == [other.files, other.keys]
      end
      alias eql? ==

      def hash
        [self.class, files, keys].hash
      end
    end

    # Parsed `boundaries:` section. `Config#boundaries` is nil when it is absent.
    class Boundaries < Section
      attributes :packages, :sources, :exclude, :host, :public_path, :inflections, :yaml_references

      def self.parse(raw)
        return nil if raw.nil?
        raise Error, 'boundaries must be a mapping' unless raw.is_a?(Hash)

        unknown = raw.keys - members
        raise Error, "boundaries has unknown keys: #{unknown.join(', ')}" if unknown.any?

        new(
          packages: patterns(raw, :packages, required: true),
          sources: patterns(raw, :sources, required: true),
          exclude: patterns(raw, :exclude, required: false),
          host: patterns(raw, :host, required: false, default: DEFAULT_BOUNDARIES_HOST),
          public_path: single(raw, :public_path, 'public'),
          inflections: single(raw, :inflections, nil),
          yaml_references: yaml_references(raw)
        )
      end

      def self.patterns(raw, key, required:, default: [])
        raise Error, "boundaries.#{key} is required" if required && !raw.key?(key)
        return default.dup.freeze unless raw.key?(key)

        values = raw[key]
        raise Error, "boundaries.#{key} must be an array" unless values.is_a?(Array)
        raise Error, "boundaries.#{key} must not be empty" if values.empty? && %i[packages sources].include?(key)

        values.map { |value| relative(key, value) }.uniq.freeze
      end

      def self.yaml_references(raw)
        return [].freeze unless raw.key?(:yaml_references)

        entries = raw[:yaml_references]
        raise Error, 'boundaries.yaml_references must be an array' unless entries.is_a?(Array)

        entries.map { |entry| yaml_reference(entry) }.freeze
      end

      def self.yaml_reference(entry)
        raise Error, 'boundaries.yaml_references entries must be mappings' unless entry.is_a?(Hash)

        unknown = entry.keys - %i[files keys]
        raise Error, "boundaries.yaml_references entries have unknown keys: #{unknown.join(', ')}" if unknown.any?

        missing = %i[files keys] - entry.keys
        raise Error, "boundaries.yaml_references entries need files and keys (missing: #{missing.join(', ')})" if missing.any?

        files = yaml_list(entry[:files], :files) { |value| relative('yaml_references.files', value) }
        keys = yaml_list(entry[:keys], :keys) { |value| key_name(value) }

        YamlReference.new(files:, keys:)
      end

      def self.yaml_list(values, name, &)
        raise Error, "boundaries.yaml_references.#{name} must be an array" unless values.is_a?(Array)
        raise Error, "boundaries.yaml_references.#{name} must not be empty" if values.empty?

        values.map(&).uniq.freeze
      end

      def self.key_name(value)
        raise Error, 'boundaries.yaml_references.keys entries must be non-empty strings' unless value.is_a?(String) && !value.empty?

        value.dup.freeze
      end

      def self.single(raw, key, default)
        raw.key?(key) ? relative(key, raw[key]) : default
      end

      def self.relative(key, value)
        raise Error, "boundaries.#{key} entries must be non-empty strings" unless value.is_a?(String) && !value.empty?
        raise Error, "boundaries.#{key} entries must be relative to the repository root: #{value}" if value.start_with?(File::SEPARATOR)
        raise Error, "boundaries.#{key} entries must stay inside the repository root: #{value}" if value.split(File::SEPARATOR).include?('..')

        clean = Pathname(value).cleanpath.to_s
        raise Error, "boundaries.#{key} entries must stay inside the repository root: #{value}" if clean == '.'

        clean.freeze
      end
      private_class_method :patterns, :yaml_references, :yaml_reference, :yaml_list, :key_name, :single, :relative
    end
  end
end
