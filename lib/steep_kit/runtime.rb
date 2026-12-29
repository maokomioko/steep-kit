require 'json'
require 'optparse'
require 'pathname'
require 'rbs'
require 'rbs/cli'
require 'rbs/test'
require 'shellwords'
require_relative 'config'
require_relative 'source_files'
require_relative 'steep'

module SteepKit
  # Runtime RBS verification harness built on RBS::Test::Tester.
  #
  # Loads inline RBS from configured signature_paths alongside classic `sig/`
  # trees, applies generic RBS::Test fixes (prepended method ownership,
  # ruby2_keywords discrimination, setter return semantics), optionally adapts
  # ActiveSupport::TimeWithZone and ActiveRecord relations when loaded, and
  # explains nested record/array/hash mismatches or logs them as JSONL.
  module Runtime
    DEFAULT_UNCHECKED_CLASSES = %w[
      ::RSpec::Mocks::Double
      ::RSpec::Mocks::InstanceVerifyingDouble
      ::RSpec::Mocks::ObjectVerifyingDouble
      ::RSpec::Mocks::ClassVerifyingDouble
    ].freeze

    module OwnMethodChain
      def setup_alias_method_chain(klass, target, random:)
        own = klass.instance_method(target)
        own = own.super_method until own.nil? || own.owner == klass
        return super if own.nil? || klass.instance_method(target).owner == klass

        with_method, without_method = alias_names(target, random)
        klass.define_method(without_method, own)
        klass.alias_method(target, with_method)
        klass.send(own_visibility(klass, without_method), target)
      end

      private

      def own_visibility(klass, name)
        return :private if klass.private_method_defined?(name)
        return :protected if klass.protected_method_defined?(name)

        :public
      end
    end

    module KeywordFlag
      def keyword?(value)
        super && ::Hash.ruby2_keywords_hash?(value)
      end
    end

    # Accepts ActiveSupport::TimeWithZone as `::Time` and ActiveRecord relation
    # subclasses/proxies covariantly when those libraries are loaded.
    module FrameworkConventions
      RELATION_NAMES = %i[
        ActiveRecord_Relation
        ActiveRecord_AssociationRelation
        ActiveRecord_Associations_CollectionProxy
      ].freeze

      def value(val, type)
        super || (type.is_a?(RBS::Types::ClassInstance) && (zone_time?(val, type.name) || relation?(val, type.name)))
      end

      private

      def zone_time?(val, name)
        defined?(::ActiveSupport::TimeWithZone) && name.to_s == '::Time' && RBS::Test::IS_AP.bind_call(val, ::ActiveSupport::TimeWithZone)
      end

      def relation?(val, name)
        return false unless defined?(::ActiveRecord::Relation) && RELATION_NAMES.include?(name.name)

        model = get_class(name.namespace.to_type_name)
        model.is_a?(::Class) && relation_kinds(name.name).any? { |kind| RBS::Test::IS_AP.bind_call(val, kind) } && val.klass <= model
      end

      def relation_kinds(relation_name)
        return [::ActiveRecord::Relation] if relation_name == :ActiveRecord_Relation

        [::ActiveRecord::AssociationRelation, ::ActiveRecord::Associations::CollectionProxy]
      end
    end

    module WriterReturn
      WRITER = /\A[[:alpha:]_]\w*=\z/

      def return(method_name, *, return_error:, **)
        super unless return_error == RBS::Test::Errors::ReturnTypeError && WRITER.match?(method_name)
      end
    end

    class Explainer
      def explain(check, error, trace)
        case error
        when RBS::Test::Errors::ArgumentTypeError, RBS::Test::Errors::BlockArgumentTypeError
          mismatch(check, error.value, error.param.type, error.param.name&.to_s || 'argument')
        when RBS::Test::Errors::ReturnTypeError, RBS::Test::Errors::BlockReturnTypeError
          mismatch(check, error.value, error.type, 'return')
        else
          arguments = trace.method_call.arguments.map { |argument| describe(argument) }.join(', ')
          "#{demodulize(error.class.name)}: given (#{arguments})"
        end
      end

      def describe(value)
        klass = RBS::Test::CLASS.bind_call(value)
        case value
        when ::Hash then "#{klass}{#{value.keys.first(6).map(&:inspect).join(', ')}}"
        when ::Numeric, ::String, ::Symbol, nil, true, false then "#{klass} #{value.inspect[0, 40]}"
        else klass.to_s
        end
      end

      def demodulize(name)
        name.to_s.split('::').last
      end

      private

      def mismatch(check, value, type, path)
        type = check.builder.expand_alias2(type.name.absolute!, type.args) while type.is_a?(RBS::Types::Alias)
        refused = parts(value, type, path)&.find { |part, part_type, _| !check.value(part, part_type) }
        refused ? mismatch(check, *refused) : "#{path}: expected `#{type}`, given #{describe(value)}"
      end

      def parts(value, type, path)
        case type
        when RBS::Types::Optional then [[value, type.type, path]] unless value.nil?
        when RBS::Types::Record then record_parts(value, type, path)
        when RBS::Types::Tuple then tuple_parts(value, type, path)
        when RBS::Types::ClassInstance then collection_parts(value, type, path)
        end
      end

      def record_parts(value, type, path)
        return unless RBS::Test::IS_AP.bind_call(value, ::Hash)

        type.fields.map { |key, field| [value[key], field, "#{path}[#{key.inspect}]"] }
      end

      def tuple_parts(value, type, path)
        return unless RBS::Test::IS_AP.bind_call(value, ::Array)

        type.types.each_with_index.map { |item, index| [value[index], item, "#{path}[#{index}]"] }
      end

      def collection_parts(value, type, path)
        key_type, value_type = type.args
        return unless key_type
        return array_parts(value, key_type, path) if type.name.to_s == '::Array' && RBS::Test::IS_AP.bind_call(value, ::Array)
        return unless type.name.to_s == '::Hash' && RBS::Test::IS_AP.bind_call(value, ::Hash) && value_type

        value.flat_map { |key, item| [[key, key_type, "#{path} key"], [item, value_type, "#{path}[#{label(key)}]"]] }
      end

      def array_parts(value, element_type, path)
        value.each_with_index.map { |item, index| [item, element_type, "#{path}[#{index}]"] }
      end

      def label(key)
        key.is_a?(::String) || key.is_a?(::Symbol) || key.is_a?(::Integer) ? key.inspect : "<#{key.class}>"
      end
    end

    module Recorder
      def call(receiver, trace)
        super
      rescue RBS::Test::Tester::TypeError => e
        details = e.errors.map { |error| Runtime.explainer.explain(check, error, trace) }
        raise e.exception("#{e.message} (#{details.join('; ')})") unless Runtime.report?

        Runtime.record(e.errors.zip(details), self_class, trace, caller_locations)
      end
    end

    class Session
      def initialize(root:, **options)
        @root = Pathname(root).expand_path
        assign_target_options(options)
        assign_runtime_options(options)
      end

      def report?
        @mode == 'report'
      end

      def install
        raise Error, 'RBS_TEST_TARGET (or target:) must be set for SteepKit::Runtime' if @target.nil? || @target.empty?

        RBS.logger_level = @loglevel

        tester = RBS::Test::Tester.new(env: environment)
        targets(tester.env).each { |klass| install_on(tester, klass) }
        @stderr.puts("steep-kit runtime: checking #{tester.targets.size} modules")
        tester
      end

      def record(violations, self_class, trace, locations)
        frames = filtered_frames(locations)

        Pathname(@log_path).dirname.mkpath
        File.open(@log_path, 'a') do |file|
          violations.each { |violation, detail| file.puts(JSON.generate(entry(violation, detail, self_class, trace, frames))) }
        end
      end

      private

      def assign_target_options(options)
        @target = options.fetch(:target) { ENV.fetch('RBS_TEST_TARGET', nil) }
        @skip = options.fetch(:skip) { ENV.fetch('RBS_TEST_SKIP', '') }.to_s
        @libraries = Array(options[:libraries])
        @signature_dirs = options[:signature_dirs]
        @unchecked_classes = Array(options.fetch(:unchecked_classes, DEFAULT_UNCHECKED_CLASSES))
      end

      def assign_runtime_options(options)
        @mode = options.fetch(:mode) { ENV.fetch('RBS_RUNTIME', nil) }
        @log_path = options[:log_path] || ENV.fetch('RBS_RUNTIME_LOG', @root.join('tmp/rbs_runtime.jsonl').to_s)
        @sample_size = options.fetch(:sample_size, 100)
        @opt = options.fetch(:opt) { ENV.fetch('RBS_TEST_OPT', nil) }
        @loglevel = options.fetch(:loglevel) { ENV.fetch('RBS_TEST_LOGLEVEL', 'warn') }
        @stderr = options.fetch(:stderr, $stderr)
      end

      def install_on(tester, klass)
        tester.install!(klass, sample_size: @sample_size, unchecked_classes: @unchecked_classes)
      rescue RBS::BaseError, NameError => e
        @stderr.puts("steep-kit runtime: #{klass} not checked: #{e.class}: #{e.message.lines.first}")
      end

      def environment
        config = load_config
        options = RBS::CLI::LibraryOptions.new

        OptionParser.new { |parser| options.setup_library_options(parser) }.parse!(library_argv(config))

        env = RBS::Environment.from_loader(options.loader)
        add_gem_signatures(env, config) if config
        add_inline_sources(env, config) if config
        env.resolve_type_names
      end

      def load_config
        return unless Config.locate(root: @root)

        Config.load(root: @root)
      end

      def library_argv(config)
        return Shellwords.shellsplit(@opt) if @opt

        dirs = (@signature_dirs || discovered_signature_dirs(config)).flat_map { |dir| ['-I', dir.to_s] }
        libraries = (@libraries + (config ? config.libraries : [])).uniq
        libs = libraries.flat_map { |library| ['-r', library.to_s] }

        dirs + libs
      end

      def discovered_signature_dirs(config)
        sig_root = @root.join('sig')
        dirs = sig_root.directory? ? sig_root.children.select(&:directory?).sort : []
        projected = config && @root.join(config.projected_root)

        dirs << projected if projected&.directory? && !dirs.include?(projected)
        dirs.map(&:to_s)
      end

      def add_gem_signatures(env, config)
        config.gem_signature_paths.each do |relative_or_abs|
          target = Pathname(relative_or_abs).expand_path(config.root)
          files = target.directory? ? target.glob('**/*.rbs').sort : [target]
          files.each { |file| add_rbs_file(env, file) }
        end
      end

      def add_rbs_file(env, file)
        buffer = RBS::Buffer.new(name: file.to_s, content: file.read(encoding: 'UTF-8'))
        _, directives, declarations = RBS::Parser.parse_signature(buffer)

        env.add_source(RBS::Source::RBS.new(buffer, directives, declarations))
      end

      def add_inline_sources(env, config)
        SourceFiles.new(root: config.root, exclude: config.exclude_patterns).analyses(config.signature_paths).each do |analysis|
          env.add_source(analysis.rbs_source)
        end
      end

      def targets(env)
        named = ObjectSpace.each_object(Module).map { |mod| [Module.instance_method(:name).bind_call(mod), mod] }
        targeted = named.select { |name, _| name && target?(name) && env.module_name?(RBS::TypeName.parse("::#{name}")) }

        targeted.sort_by(&:first).map(&:last)
      end

      def target?(name)
        matches?(@target, name) && !matches?(@skip, name)
      end

      def matches?(list, name)
        list.split(',').map(&:strip).any? do |filter|
          next false if filter.empty?

          filter.end_with?('*') ? name.start_with?(filter.chomp('*')) || name == filter.chomp('::*') : name == filter
        end
      end

      def filtered_frames(locations)
        root_prefix = "#{@root}#{File::SEPARATOR}"
        locations.map(&:to_s).select do |frame|
          frame.start_with?(root_prefix) || frame.match?(%r{/(app|lib|packs|slices|adapters|spec|test)/})
        end.grep_v(%r{/gems/|steep_kit/runtime})
      end

      def entry(violation, detail, self_class, trace, frames)
        {
          error: Runtime.explainer.demodulize(violation.class.name),
          klass: self_class.to_s,
          method: trace.method_name,
          detail:,
          message: RBS::Test::Errors.to_string(violation),
          example: (::RSpec.current_example&.id if defined?(::RSpec) && ::RSpec.respond_to?(:current_example)),
          frames: frames.first(4)
        }
      end
    end

    class << self
      attr_reader :session

      def explainer
        @explainer ||= Explainer.new
      end

      def install_patches!
        prepend_once(RBS::Test::Hook.singleton_class, OwnMethodChain)
        prepend_once(RBS::Test::TypeCheck, KeywordFlag)
        prepend_once(RBS::Test::TypeCheck, FrameworkConventions)
        prepend_once(RBS::Test::TypeCheck, WriterReturn)
        prepend_once(RBS::Test::Tester::MethodCallTester, Recorder)
      end

      def install(**)
        install_patches!
        @session = Session.new(**)
        @session.install
      end

      def report?
        @session&.report? || false
      end

      def record(...)
        @session&.record(...)
      end

      private

      def prepend_once(target, mod)
        target.prepend(mod) unless target.ancestors.include?(mod)
      end
    end
  end
end
