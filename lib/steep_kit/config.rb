require 'pathname'
require 'yaml'
require_relative 'conventions'
require_relative 'error'
require_relative 'paths'
require_relative 'settings'

module SteepKit
  class Config
    CONFIG_FILES = %w[.steep-kit.yml config/steep_kit.yml config/steep-kit.yml].freeze
    DEFAULT_PROJECTED_ROOT = 'sig/projected'.freeze
    REQUIRED_KEYS = %i[signature_paths].freeze
    OPTIONAL_KEYS = %i[checked_paths projected_root projections checks steep mixins superclasses rbs_rails].freeze
    OPTION_KEYS = %i[config_path projections checks steep mixins superclasses rbs_rails].freeze

    attr_reader :root, :config_path, :signature_paths, :checked_paths, :donor_paths, :projected_root,
                :projections, :checks, :steep, :rbs_rails, :conventions

    class << self
      attr_reader :current
    end

    def self.install(config)
      @current = config
      Conventions.install(config ? config.conventions : Conventions.new)
      config
    end

    def self.steep_settings
      @current ? @current.steep : Settings::Steep.default
    end

    def self.rbs_rails_settings
      @current ? @current.rbs_rails : Settings::RbsRails.default
    end

    def self.locate(root:)
      root = Pathname(root).expand_path

      CONFIG_FILES.map { |relative| root.join(relative) }.find(&:file?)
    end

    def self.load(root:, path: nil)
      root = Pathname(root).expand_path
      file = resolve_config_file(root, path)
      attributes = YAML.safe_load(file.read(encoding: 'UTF-8'), symbolize_names: true)
      validate_document!(attributes, file)

      config = new(root:, config_path: Paths.relative_within(file, root), **attributes)
      install(config)
    rescue Psych::Exception => e
      raise Error, "invalid steep-kit config #{file}: #{e.message}"
    end

    def self.resolve_config_file(root, path)
      if path
        candidate = Pathname(path).expand_path(root)
        raise Error, "steep-kit config does not exist: #{candidate}" unless candidate.file?

        return candidate
      end

      locate(root:) or raise Error, "steep-kit config does not exist under #{root} (looked for #{CONFIG_FILES.join(', ')})"
    end

    def self.validate_document!(attributes, path)
      raise Error, "steep-kit config must contain a mapping: #{path}" unless attributes.is_a?(Hash)

      missing = REQUIRED_KEYS - attributes.keys
      unknown = attributes.keys - REQUIRED_KEYS - OPTIONAL_KEYS
      raise Error, "steep-kit config is missing: #{missing.join(', ')}" if missing.any?
      raise Error, "steep-kit config has unknown keys: #{unknown.join(', ')}" if unknown.any?
    end
    private_class_method :resolve_config_file, :validate_document!

    def initialize(root:, signature_paths:, checked_paths: nil, projected_root: DEFAULT_PROJECTED_ROOT, **options)
      @root = Pathname(root).expand_path
      raise Error, "repository root does not exist: #{@root}" unless @root.directory?

      assign_paths(signature_paths, checked_paths, projected_root)
      assign_settings(options)
      freeze
    end

    private

    def assign_paths(signature_paths, checked_paths, projected_root)
      @signature_paths = normalize_paths(:signature_paths, signature_paths)
      @checked_paths = checked_paths.nil? ? @signature_paths : normalize_paths(:checked_paths, checked_paths)
      validate_checked_coverage!
      @donor_paths = @signature_paths.reject { |path| covered_by?(@checked_paths, path) }.freeze
      @projected_root = normalize_relative_path(:projected_root, projected_root)
    end

    def assign_settings(options)
      validate_options!(options)
      @config_path = options[:config_path]&.dup&.freeze
      @projections = Settings::Projections.parse(options[:projections])
      @checks = Settings::Checks.parse(options[:checks])
      @steep = Settings::Steep.parse(options[:steep])
      @rbs_rails = Settings::RbsRails.parse(options[:rbs_rails])
      @conventions = Conventions.parse(mixins: options[:mixins], superclasses: options[:superclasses])
    end

    def validate_options!(options)
      unknown = options.keys - OPTION_KEYS
      raise Error, "steep-kit config has unknown keys: #{unknown.join(', ')}" if unknown.any?
    end

    def validate_checked_coverage!
      uncovered = @checked_paths.reject { |path| covered_by?(@signature_paths, path) }
      raise Error, "checked_paths entries are not covered by signature_paths: #{uncovered.join(', ')}" if uncovered.any?
    end

    def normalize_paths(key, values)
      raise Error, "#{key} must be an array" unless values.is_a?(Array)

      values.map { |value| normalize_relative_path(key, value) }.uniq.freeze
    end

    def normalize_relative_path(key, value)
      raise Error, "#{key} entries must be strings" unless value.is_a?(String)
      raise Error, "#{key} entries cannot be empty" if value.empty?

      path = Pathname(value)
      raise Error, "#{key} entries must be relative to the repository root: #{value}" if path.absolute?

      clean = path.cleanpath.to_s
      escapes_root = clean == '.' || clean == '..' || clean.start_with?("..#{File::SEPARATOR}")
      raise Error, "#{key} entries must stay inside the repository root: #{value}" if escapes_root

      clean.freeze
    end

    def covered_by?(covering_paths, path)
      covering_paths.any? { |covering| Paths.within?(path, covering) }
    end
  end
end
