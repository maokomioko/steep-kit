require 'pathname'
require_relative '../error'
require_relative '../settings/section'
require_relative 'file_kinds'

module SteepKit
  module Settings
    DEFAULT_BOUNDARIES_HOST = %w[app lib].freeze

    # One `boundaries.yaml_references` entry: the YAML files to read, and for each mapping key whose values name
    # constants the patterns of the files that may define them.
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
      attributes :packages, :sources, :exclude, :host, :host_configured, :ruby_extensions, :public_path, :inflections, :yaml_references

      # An entry the user wrote must exist; the default entries (`host` when it is not configured) may be absent.
      def host_configured?
        host_configured
      end

      # Naming `host` configures it, unless the caller says otherwise.
      def with(**overrides)
        overrides = { host_configured: true, **overrides } if overrides.key?(:host)

        super
      end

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
          host_configured: raw.key?(:host),
          ruby_extensions: ruby_extensions(raw),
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

      def self.ruby_extensions(raw)
        return [].freeze unless raw.key?(:ruby_extensions)

        values = raw[:ruby_extensions]
        raise Error, 'boundaries.ruby_extensions must be an array' unless values.is_a?(Array)

        values.map { |value| ruby_extension(value) }.uniq.freeze
      end

      def self.ruby_extension(value)
        unless value.is_a?(String) && value.match?(/\A\w+\z/)
          raise Error,
                "boundaries.ruby_extensions entries must be extensions without a dot (letters, digits and underscores): #{value.inspect}"
        end

        raise Error, "boundaries.ruby_extensions entry #{value} is always read as ERB" if ".#{value}" == ::SteepKit::Boundaries::FileKinds::ERB_EXTENSION
        raise Error, "boundaries.ruby_extensions entry #{value} is already read as Ruby" if ::SteepKit::Boundaries::FileKinds::RUBY_EXTENSIONS.include?(".#{value}")

        value.dup.freeze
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

        files = yaml_files(entry[:files])
        keys = yaml_keys(entry[:keys])

        YamlReference.new(files:, keys:)
      end

      def self.yaml_files(values)
        raise Error, 'boundaries.yaml_references.files must be an array' unless values.is_a?(Array)
        raise Error, 'boundaries.yaml_references.files must not be empty' if values.empty?

        values.map { |value| relative('yaml_references.files', value) }.uniq.freeze
      end

      def self.yaml_keys(values)
        raise Error, 'boundaries.yaml_references.keys must be a mapping of key to owner patterns (for example keys: { job: [\'packs/*/jobs/**/*.rb\'] })' if values.is_a?(Array)
        raise Error, 'boundaries.yaml_references.keys must be a mapping of key to owner patterns' unless values.is_a?(Hash)
        raise Error, 'boundaries.yaml_references.keys must not be empty' if values.empty?

        values.to_h { |name, patterns| key_patterns(key_name(name), patterns) }.freeze
      end

      def self.key_name(value)
        name = value.to_s
        raise Error, 'boundaries.yaml_references.keys entries must be non-empty strings' unless (value.is_a?(String) || value.is_a?(Symbol)) && !name.empty?

        raise Error, "boundaries.yaml_references.keys entries must not start with ':' (a symbol-style key such as :job: is matched by job)" if name.start_with?(':')

        name.dup.freeze
      end

      def self.key_patterns(name, patterns)
        raise Error, "boundaries.yaml_references.keys.#{name} must be a non-empty array of patterns" unless patterns.is_a?(Array) && !patterns.empty?

        [name, patterns.map { |pattern| relative("yaml_references.keys.#{name}", pattern) }.uniq.freeze]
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
      private_class_method :patterns, :ruby_extensions, :ruby_extension, :yaml_references, :yaml_reference, :yaml_files, :yaml_keys, :key_name, :key_patterns, :single, :relative
    end
  end
end
