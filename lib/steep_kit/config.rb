require 'pathname'
require 'yaml'
require_relative 'conventions'
require_relative 'error'
require_relative 'path_patterns'
require_relative 'paths'
require_relative 'settings'

module SteepKit
  class Config
    CONFIG_FILES = %w[.steep-kit.yml config/steep_kit.yml config/steep-kit.yml].freeze
    DEFAULT_PROJECTED_ROOT = 'sig/projected'.freeze
    REQUIRED_KEYS = %i[signature_paths].freeze
    OPTIONAL_KEYS = %i[
      checked_paths exclude_paths projected_root libraries gem_signatures emit_path
      projections checks steep mixins superclasses rbs_rails boundaries
    ].freeze
    OPTION_KEYS = %i[
      config_path exclude_paths libraries gem_signatures emit_path
      projections checks steep mixins superclasses rbs_rails boundaries
    ].freeze

    GEM_SIGNATURE_KEYS = %i[gem path].freeze

    class GemSignature
      attr_reader :gem, :path

      def self.parse_all(raw)
        return [].freeze if raw.nil?
        raise Error, 'gem_signatures must be an array' unless raw.is_a?(Array)

        raw.map { |entry| parse(entry) }.uniq.freeze
      end

      def self.parse(entry)
        case entry
        when String
          raise Error, 'gem_signatures entries cannot be empty' if entry.empty?

          new(gem: entry.dup.freeze, path: "sig/#{entry}.rbs".freeze)
        when Hash then parse_mapping(entry)
        else raise Error, 'gem_signatures entries must be strings or mappings'
        end
      end

      def self.parse_mapping(entry)
        unknown = entry.keys - GEM_SIGNATURE_KEYS
        raise Error, "gem_signatures entries have unknown keys: #{unknown.join(', ')}" if unknown.any?

        gem = validate_gem(entry[:gem])
        path = validate_path(entry.fetch(:path, "sig/#{gem}.rbs"))

        new(gem:, path:)
      end

      def self.validate_gem(gem)
        raise Error, 'gem_signatures entries require a non-empty gem name' unless gem.is_a?(String) && !gem.empty?

        gem.dup.freeze
      end

      def self.validate_path(path)
        valid = path.is_a?(String) && !path.empty? && !Pathname(path).absolute?
        raise Error, 'gem_signatures path must be a non-empty relative string' unless valid

        Pathname(path).cleanpath.to_s.freeze
      end
      private_class_method :parse, :parse_mapping, :validate_gem, :validate_path

      def initialize(gem:, path:)
        @gem = gem
        @path = path
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && gem == other.gem && path == other.path
      end
      alias eql? ==

      def hash
        [gem, path].hash
      end
    end

    attr_reader :root,
                :config_path,
                :signature_paths,
                :checked_paths,
                :donor_paths,
                :projected_root,
                :signature_patterns,
                :checked_patterns,
                :exclude_patterns,
                :exclude_paths,
                :libraries,
                :gem_signatures,
                :emit_path,
                :projections,
                :checks,
                :steep,
                :rbs_rails,
                :boundaries,
                :conventions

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

      validate_options!(options)
      assign_paths(signature_paths, checked_paths, options[:exclude_paths], projected_root)
      assign_settings(options)
      freeze
    end

    def expand_signature_paths
      PathPatterns.expand(@root, @signature_patterns, exclude: @exclude_patterns)
    end

    def watch_roots
      PathPatterns.watch_roots(@root, @signature_patterns)
    end

    def gem_signature_paths(specs: Gem.loaded_specs)
      @gem_signatures.map { |entry| resolve_gem_signature(entry, specs) }
    end

    # Wires this config onto a Steepfile `target` DSL block: libraries,
    # gem_signatures, projected_root, checked_paths, exclude_paths, and
    # (when donor_paths is non-empty) a silent donor group.
    def apply_to(target, donors: :donors, projected: true, specs: Gem.loaded_specs)
      @libraries.each { |lib| target.library(lib) }
      gem_signature_paths(specs:).each { |path| target.signature(path) }
      target.signature(@projected_root) if projected
      @checked_paths.each { |path| target.check(path, inline: true) }
      @exclude_paths.each { |path| target.ignore(path, inline: true) }
      apply_donors(target, donors) if donors && @donor_paths.any?
    end

    private

    def assign_paths(signature_paths, checked_paths, exclude_paths, projected_root)
      @signature_patterns = normalize_paths(:signature_paths, signature_paths)
      @checked_patterns = checked_paths.nil? ? @signature_patterns : normalize_paths(:checked_paths, checked_paths)
      @exclude_patterns = exclude_paths.nil? ? [].freeze : normalize_paths(:exclude_paths, exclude_paths)
      @exclude_paths = PathPatterns.expand_exclusions(@root, @exclude_patterns)
      @signature_paths = PathPatterns.expand(@root, @signature_patterns, exclude: @exclude_patterns)
      @checked_paths = checked_paths.nil? ? @signature_paths : PathPatterns.expand(@root, @checked_patterns, exclude: @exclude_patterns)
      validate_checked_coverage!
      @donor_paths = @signature_paths.reject { |path| covered_by?(@checked_paths, path) }.freeze
      @projected_root = normalize_relative_path(:projected_root, projected_root)
    end

    def assign_settings(options)
      assign_host_options(options)
      @projections = Settings::Projections.parse(options[:projections])
      @checks = Settings::Checks.parse(options[:checks])
      @steep = Settings::Steep.parse(options[:steep])
      @rbs_rails = Settings::RbsRails.parse(options[:rbs_rails])
      @boundaries = Settings::Boundaries.parse(options[:boundaries])
      @conventions = Conventions.parse(mixins: options[:mixins], superclasses: options[:superclasses])
    end

    def assign_host_options(options)
      @config_path = options[:config_path]&.dup&.freeze
      @libraries = parse_libraries(options[:libraries])
      @gem_signatures = GemSignature.parse_all(options[:gem_signatures])
      @emit_path = parse_emit_path(options[:emit_path])
    end

    def validate_options!(options)
      unknown = options.keys - OPTION_KEYS
      raise Error, "steep-kit config has unknown keys: #{unknown.join(', ')}" if unknown.any?
    end

    def validate_checked_coverage!
      uncovered = @checked_paths.reject { |path| covered_by?(@signature_paths, path) }
      raise Error, "checked_paths entries are not covered by signature_paths: #{uncovered.join(', ')}" if uncovered.any?
    end

    def parse_libraries(raw)
      return [].freeze if raw.nil?
      raise Error, 'libraries must be an array' unless raw.is_a?(Array)

      raw.map do |entry|
        raise Error, 'libraries entries must be non-empty strings' unless entry.is_a?(String) && !entry.empty?

        entry.dup.freeze
      end.uniq.freeze
    end

    def parse_emit_path(raw)
      return nil if raw.nil?

      path = normalize_relative_path(:emit_path, raw)
      raise Error, "emit_path must end in .rbs: #{raw}" unless path.end_with?('.rbs')

      path
    end

    def resolve_gem_signature(entry, specs)
      spec = specs[entry.gem] or raise Error, "gem_signatures gem is not loaded: #{entry.gem}"

      target = Pathname(spec.full_gem_path).join(entry.path)
      raise Error, "gem_signatures path does not exist: #{target}" unless target.exist?

      target.relative_path_from(@root).to_s
    rescue ArgumentError
      target.to_s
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

    def apply_donors(target, group_name)
      donor_list = @donor_paths
      ignored = (@checked_paths + @exclude_paths).uniq

      target.group(group_name) do
        donor_list.each { |path| check path, inline: true }
        ignored.each { |path| ignore path, inline: true }
        configure_code_diagnostics(::Steep::Diagnostic::Ruby.silent)
      end
    end

    def covered_by?(covering_paths, path)
      covering_paths.any? { |covering| Paths.within?(path, covering) }
    end
  end
end
