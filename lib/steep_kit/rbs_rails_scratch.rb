require 'pathname'
require_relative 'config'
require_relative 'error'
require_relative 'paths'
require_relative 'rbs_rails_postprocess'

module SteepKit
  # The ActiveRecord/Rails side of `steep-kit rbs-rails`: loads the committed
  # schema (`db/schema.rb` or `db/structure.sql`) into a purged scratch database
  # (unless load_schema: false), generates model (and full-run path helper)
  # signatures via rbs_rails, runs RbsRailsPostprocess, and removes stale files.
  class RbsRailsScratch
    CONFIG_FILES = %w[.rbs_rails.rb config/rbs_rails.rb].freeze
    GENERATED_HEADER = '# resolve-type-names: false'.freeze

    class Generator
      def initialize(root)
        @root = root
      end

      def configuration
        @configuration ||= begin
          require 'rbs_rails'
          require 'rbs_rails/cli'
          config_file = CONFIG_FILES.map { |name| @root.join(name) }.find(&:file?)
          load(config_file.to_s) if config_file
          RbsRails::CLI::Configuration.instance
        end
      end

      def signature_root = Pathname(configuration.signature_root_dir)
      def ignored?(klass) = configuration.ignored_model?(klass)
      def generatable?(klass) = RbsRails::ActiveRecord.generatable?(klass)
      def model_rbs(klass) = RbsRails::ActiveRecord.class_to_rbs(klass)
      def path_helpers_rbs = RbsRails::PathHelpers.generate

      def write(path, content)
        path.dirname.mkpath
        RbsRails::Util::FileWriter.new(path).write(content)
      end
    end

    class Runtime
      attr_reader :application, :base, :database_tasks, :hash_config, :schema_format

      def initialize(application: nil, base: nil, database_tasks: nil, hash_config: nil, schema_format: :ruby)
        @application = application
        @base = base
        @database_tasks = database_tasks
        @hash_config = hash_config
        @schema_format = schema_format
        freeze
      end

      def ==(other)
        other.is_a?(self.class) &&
          [application, base, database_tasks, hash_config, schema_format] ==
            [other.application, other.base, other.database_tasks, other.hash_config, other.schema_format]
      end
      alias eql? ==

      def hash
        [self.class, application, base, database_tasks, hash_config, schema_format].hash
      end

      def self.current
        format = defined?(::ActiveRecord) && ::ActiveRecord.respond_to?(:schema_format) ? ::ActiveRecord.schema_format : :ruby

        new(
          application: (defined?(::Rails) ? ::Rails.application : nil),
          base: ActiveRecord::Base,
          database_tasks: ActiveRecord::Tasks::DatabaseTasks,
          hash_config: ActiveRecord::DatabaseConfigurations::HashConfig,
          schema_format: format
        )
      end
    end

    def initialize(root:, only: nil, stdout: $stdout, runtime: Runtime.current, **options)
      @root = Pathname(root).expand_path
      @only = only
      @stdout = stdout
      @runtime = runtime
      @generator = options.fetch(:generator) { Generator.new(@root) }
      @settings = options.fetch(:settings) { Config.rbs_rails_settings }
      @load_schema = options.fetch(:load_schema, true)
    end

    def call
      @stdout.puts("rbs-rails: limiting to #{@only.join(', ')}") if @only
      load_schema if @load_schema

      signatures = generated_models.to_h { |klass| [signature_path(klass), signature(klass)] }
      outputs = build_outputs(signatures)

      outputs.each { |path, rbs| @generator.write(path, rbs) }
      report(signatures.values)
      @only ? remove_moved_stale(outputs.keys) : remove_stale(outputs.keys)
    end

    private

    def build_outputs(signatures)
      outputs = signatures.transform_values(&:rbs)
      include_helpers = !@only && @settings.path_helpers && @generator.respond_to?(:path_helpers_rbs)

      outputs[@generator.signature_root.join('path_helpers.rbs')] = @generator.path_helpers_rbs if include_helpers
      outputs
    end

    def primary_config
      @primary_config ||= @runtime.base.connection_db_config
    end

    def scratch_config
      @scratch_config ||= begin
        original = primary_config
        suffix = @settings.scratch_suffix
        hash = original.configuration_hash.except(:url).merge(database: "#{original.database}#{suffix}")
        @runtime.hash_config.new(original.env_name, "#{original.name}#{suffix}", hash)
      end
    end

    def load_schema
      config = scratch_config
      format = @runtime.schema_format

      file = @runtime.database_tasks.schema_dump_path(primary_config, format) or raise Error, 'the primary database has no schema file'
      @stdout.puts("rbs-rails: loading #{file} into #{config.database}")

      tasks = @runtime.database_tasks
      tasks.purge(config)
      tasks.with_temporary_connection(config) { tasks.load_schema(config, format, file) }

      @runtime.base.establish_connection(config)
    end

    def generated_models
      @runtime.application&.eager_load!

      models = @runtime.base.descendants.select { |klass| candidate?(klass) }
      check_names!(models)
      check_tables!(models)

      raise Error, 'found no model to generate; check config/rbs_rails.rb' if models.empty?

      models
    end

    def candidate?(klass)
      name = klass.name or return false

      return false if @only && !@only.include?(name)
      return false if @generator.ignored?(klass)

      !klass.abstract_class?
    end

    def check_names!(models)
      unknown = @only.to_a - models.map(&:name)
      raise Error, "no model to generate named #{unknown.join(', ')} (unknown, abstract, or ignored by config/rbs_rails.rb)" if unknown.any?
    end

    def check_tables!(models)
      missing = models.reject { |klass| table?(klass) }.map(&:name).sort
      raise Error, "no table for #{missing.join(', ')}: run the pending migrations or ignore the model in config/rbs_rails.rb" if missing.any?
    end

    def table?(klass)
      @generator.generatable?(klass)
    rescue StandardError => e
      raise Error, "cannot read the table of #{klass.name}: #{e.message.lines.first&.strip}"
    end

    def signature(klass)
      RbsRailsPostprocess.new(klass, settings: @settings).call(@generator.model_rbs(klass))
    end

    def signature_path(klass)
      source, = Object.const_source_location(klass.name)
      relative = source && Paths.relative_within(Pathname(source), @root)

      @generator.signature_root.join(relative ? Pathname(relative).sub_ext('.rbs') : "app/models/#{klass.name.underscore}.rbs")
    end

    def report(results)
      @stdout.puts("rbs_rails_postprocess: rewrote #{results.sum(&:rewritten)} accessor line(s), annotated #{results.sum(&:annotated)} reader(s)")
    end

    def remove_stale(written)
      kept = written.map(&:expand_path)
      stale = @generator.signature_root.glob('**/*.rbs').select { |file| !kept.include?(file.expand_path) && generated?(file) }

      stale.each(&:delete)
      @stdout.puts("rbs-rails: removed #{stale.size} stale signature(s)")
    end

    def remove_moved_stale(written)
      kept = written.map(&:expand_path)
      patterns = @only.map { |name| /^\s*(?:module ::#{Regexp.escape(name)}::GeneratedAttributeMethods\b|extend ::ActiveRecord::Base::ClassMethods\[::#{Regexp.escape(name)},)/ }
      stale = @generator.signature_root.glob('**/*.rbs').select do |file|
        !kept.include?(file.expand_path) && generated?(file) && declares_any?(file, patterns)
      end

      stale.each(&:delete)
      @stdout.puts("rbs-rails: removed #{stale.size} moved signature(s)") if stale.any?
    end

    def declares_any?(file, patterns)
      content = file.read(encoding: 'UTF-8')
      patterns.any? { |pattern| pattern.match?(content) }
    end

    def generated?(file)
      file.open(encoding: 'UTF-8', &:gets)&.chomp == GENERATED_HEADER
    end
  end
end
