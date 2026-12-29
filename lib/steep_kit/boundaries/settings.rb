require 'pathname'
require_relative '../error'

module SteepKit
  module Settings
    DEFAULT_BOUNDARIES_HOST = %w[app lib].freeze

    # Parsed `boundaries:` section. `Config#boundaries` is nil when it is absent.
    class Boundaries
      KEYS = %i[packages sources exclude host public_path inflections].freeze

      attr_reader(*KEYS)

      def self.parse(raw)
        return nil if raw.nil?
        raise Error, 'boundaries must be a mapping' unless raw.is_a?(Hash)

        unknown = raw.keys - KEYS
        raise Error, "boundaries has unknown keys: #{unknown.join(', ')}" if unknown.any?

        new(
          {
            packages: patterns(raw, :packages, required: true),
            sources: patterns(raw, :sources, required: true),
            exclude: patterns(raw, :exclude, required: false),
            host: patterns(raw, :host, required: false, default: DEFAULT_BOUNDARIES_HOST),
            public_path: single(raw, :public_path, 'public'),
            inflections: single(raw, :inflections, nil)
          }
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
      private_class_method :patterns, :single, :relative

      def initialize(attributes)
        @packages = attributes.fetch(:packages)
        @sources = attributes.fetch(:sources)
        @exclude = attributes.fetch(:exclude)
        @host = attributes.fetch(:host)
        @public_path = attributes.fetch(:public_path)
        @inflections = attributes.fetch(:inflections)
        freeze
      end
    end
  end
end
