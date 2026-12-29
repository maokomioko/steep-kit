RSpec.describe SteepKit::MixinInference do
  def definition_for(source, type_name: 'Create', singleton: false, extra_rbs: nil, incremental: false)
    definition_in(environment_for(source, extra_rbs:, incremental:), type_name:, singleton:)
  end

  def definition_in(environment, type_name: 'Create', singleton: false)
    builder = RBS::DefinitionBuilder.new(env: environment)
    name = RBS::TypeName.parse("::#{type_name}")

    singleton ? builder.build_singleton(name) : builder.build_instance(name)
  end

  def environment_for(source, extra_rbs: nil, incremental: false)
    ruby = ruby_source(source)
    environment = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)

    environment.add_source(rbs_source(base_signatures))
    environment.add_source(rbs_source(extra_rbs)) if extra_rbs
    environment = environment.resolve_type_names if incremental
    environment.add_source(ruby)
    environment.resolve_type_names(only: incremental ? Set.new(ruby.declarations).compare_by_identity : nil)
  end

  def updated_environment(before, after)
    ruby = ruby_source(after)
    environment = environment_for(before).unload(['example.rb'])

    environment.add_source(ruby)
    environment.resolve_type_names(only: Set.new(ruby.declarations).compare_by_identity)
  end

  def inference_sources(environment)
    environment.sources.select { |source| source.buffer.name == SteepKit::MixinInference::Installer::BUFFER_NAME }
  end

  def inferred_rbs(environment)
    inference_sources(environment).map { |source| source.buffer.content }
  end

  def ruby_source(content)
    inline = RBS::InlineParser.parse(RBS::Buffer.new(name: 'example.rb', content:), Prism.parse(content))
    RBS::Source::Ruby.new(inline.buffer, inline.prism_result, inline.declarations, inline.diagnostics)
  end

  def rbs_source(content)
    buffer = RBS::Buffer.new(name: 'mixins.rbs', content:)
    _, directives, declarations = RBS::Parser.parse_signature(buffer)

    RBS::Source::RBS.new(buffer, directives, declarations)
  end

  let(:base_signatures) do
    <<~RBS
      module Actions
        module Base
          def call: (*untyped, **untyped) -> untyped
          def call!: (*untyped, **untyped) -> untyped
        end

        module Async
          module ClassMethods
            def call_async: (*untyped, **untyped) -> String
          end
        end

        module Lockable
          module ClassMethods
            def lock_retry_count: () -> Integer
          end
        end
      end

      module Concerns
        module Trackable
          module DSL
            def track_as: (Symbol) -> void
          end
        end
      end

      module JobRunner
        module WorkerMixin
          def jid: () -> String

          module ClassMethods
            def perform_async: (*untyped) -> String
          end
        end

        class BaseJob
          include WorkerMixin
          extend WorkerMixin::ClassMethods
        end
      end
    RBS
  end

  let(:configured_mixins) do
    {
      class_methods: [
        'Actions::Async',
        'Actions::Lockable',
        { include: 'Concerns::Trackable', extend: 'Concerns::Trackable::DSL' }
      ],
      aliases: [
        { for: 'Actions::Base', alias: 'call!', to: 'call', require_typed: true }
      ],
      nested_classes: [
        {
          for: 'Actions::Async',
          name: 'Worker',
          include: ['JobRunner::WorkerMixin'],
          extend: ['JobRunner::WorkerMixin::ClassMethods']
        }
      ]
    }
  end

  let(:async_source) do
    <<~RUBY
      class Create
        include Actions::Base
        include Actions::Async

        # @rbs () -> String
        def call
        end
      end
    RUBY
  end

  context 'with no configured conventions' do
    it 'does not inject any declarations' do
      environment = environment_for(async_source)

      expect(inferred_rbs(environment)).to be_empty
      expect(definition_in(environment).methods.fetch(:call!).method_types.map(&:to_s)).to eq(['(*untyped, **untyped) -> untyped'])
    end
  end

  context 'with configured mixin conventions' do
    let(:aliased_source) { "class Create\n  include Actions::Base\n  # @rbs (name: String) -> String\n  def call(name:)\n  end\nend\n" }
    let(:overridden_source) { "#{aliased_source.chomp.chomp('end')}  # @rbs (id: Integer) -> Integer\n  def call!(id:)\n  end\nend\n" }
    let(:explicit_worker_source) { "class Create\n  include Actions::Async\n  class Worker\n    # @rbs () -> String\n    def label\n    end\n  end\nend\n" }

    before { SteepKit::Conventions.install(SteepKit::Conventions.parse(mixins: configured_mixins)) }

    it 'types an aliased method from the target definition and preserves explicit overrides' do
      aliased = definition_for(aliased_source)
      overridden = definition_for(overridden_source)

      expect(aliased.methods.fetch(:call!).method_types.map(&:to_s)).to eq(['(name: ::String) -> ::String'])
      expect(overridden.methods.fetch(:call!).method_types.map(&:to_s)).to eq(['(id: ::Integer) -> ::Integer'])
    end

    it 'supplies missing namespaces for compact-path classes' do
      definition = definition_for("class Outer::Inner::Create\n  include Actions::Base\n  # @rbs () -> String\n  def call\n  end\nend\n", type_name: 'Outer::Inner::Create')

      expect(definition.methods.fetch(:call!).method_types.map(&:to_s)).to eq(['() -> ::String'])
    end

    it 'adds class_methods extensions for shorthand and explicit mappings' do
      source = "class Locked\n  include Actions::Lockable\n  include Concerns::Trackable\nend\n"
      singleton = definition_for(source, type_name: 'Locked', singleton: true, incremental: true)

      expect(singleton.methods).to include(:lock_retry_count, :track_as)
    end

    it 'creates and merges nested classes with includes and extends, even incrementally' do
      worker = definition_for(async_source, type_name: 'Create::Worker', incremental: true)
      merged = definition_for(explicit_worker_source, type_name: 'Create::Worker')

      expect(worker.methods).to include(:jid)
      expect(merged.methods).to include(:label, :jid)
    end

    it 'leaves a nested constant or class alias alone' do
      environment = environment_for("class Create\n  include Actions::Async\n  Worker = Class.new\nend\n")

      expect(environment.constant_entry(RBS::TypeName.parse('::Create::Worker'))).to be_a(RBS::Environment::ConstantEntry)
      expect(definition_in(environment, singleton: true).methods).to include(:call_async)
    end

    it 'drops stale inferred reopenings on unload and tracks edits' do
      environment = updated_environment(async_source, async_source.gsub(/^  include .*\n/, ''))

      expect(definition_in(environment).methods).not_to include(:call!)
      expect(environment.constant_entry(RBS::TypeName.parse('::Create::Worker'))).to be_nil
      expect(inferred_rbs(environment)).to be_empty
    end

    it 'gives inferred declarations source locations for Steep diagnostics' do
      environment = environment_for(async_source)
      source = inference_sources(environment).first
      locations = source.declarations.flat_map { |declaration| [declaration.location, *declaration.members.map(&:location)] }

      expect(locations).to all(be_a(RBS::Location))
    end
  end

  context 'with superclass-based aliases and nested class superclass' do
    let(:extra_rbs) do
      <<~RBS
        module Ledger
          class Action
            def call: (*untyped, **untyped) -> untyped
            def call!: (*untyped, **untyped) -> untyped
          end

          module Async
          end
        end
      RBS
    end
    let(:subclass_source) { "module Ledger\n  class Post < Action\n    include Async\n    # @rbs () -> Integer\n    def call\n    end\n  end\nend\n" }

    before do
      SteepKit::Conventions.install(
        SteepKit::Conventions.parse(
          mixins: {
            aliases: [{ for: 'Ledger::Action', alias: 'call!', to: 'call', require_typed: true }],
            nested_classes: [{ for: 'Ledger::Async', name: 'Worker', superclass: 'JobRunner::BaseJob' }]
          }
        )
      )
    end

    it 'resolves relative superclasses and derives nested worker classes from the configured superclass' do
      post = definition_for(subclass_source, type_name: 'Ledger::Post', extra_rbs:)
      worker = definition_for(subclass_source, type_name: 'Ledger::Post::Worker', extra_rbs:)

      expect(post.methods.fetch(:call!).method_types.map(&:to_s)).to eq(['() -> ::Integer'])
      expect(worker.ancestors.ancestors.map { |ancestor| ancestor.name.to_s }).to include('::JobRunner::BaseJob', '::JobRunner::WorkerMixin')
    end
  end
end
