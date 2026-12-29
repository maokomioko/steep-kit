require 'open3'
require 'rbconfig'

RSpec.describe SteepKit::ConcernClassMethods do
  let(:concern_source) do
    <<~RUBY
      module Searches::Base
        extend ActiveSupport::Concern

        class_methods do
          # @rbs (::String term) -> ::Array[::String]
          def call(term) = [term]
        end

        # @rbs () -> ::Array[::String]
        def call = []
      end
    RUBY
  end

  let(:transitive_concern_source) do
    <<~RUBY
      #{concern_source}
      module Searches::Audit
        extend ActiveSupport::Concern
        include Searches::Base
        module ClassMethods
          # @rbs () -> ::Integer
          def audit_count = 0
        end
      end
      class SearchJob
        include Searches::Audit
      end
    RUBY
  end

  let(:checked_concern_source) do
    <<~RUBY
      module Core
        module Store
          extend ActiveSupport::Concern

          PREFIX = 'k'.freeze

          class_methods do
            # @rbs (::String key) -> ::String
            def fetch(key) = build_key(key)

            private

            # @rbs (::String key) -> ::String
            def build_key(key) = "\#{PREFIX}_\#{key}"
          end
        end
      end
    RUBY
  end

  let(:steepfile) do
    <<~RUBY
      require 'steep_kit/steep'
      STEEP_KIT = SteepKit::Steep.setup(root: __dir__)
      target :app do
        disable_collection
        signature 'sig'
        STEEP_KIT.apply_to(self)
      end
    RUBY
  end

  def run_steep(source)
    lib = File.expand_path('../../../lib', __dir__)
    command = [RbConfig.ruby, '-I', lib, Gem.bin_path('steep', 'steep'), 'check', '--no-daemon', '-j', '1']
    files = { 'Steepfile' => steepfile, 'app/store.rb' => source, 'sig/as.rbs' => "module ActiveSupport\n  module Concern\n  end\nend\n" }

    with_fixture(files) { |root| Open3.capture3(*command, chdir: root) }
  end

  def resolve_concern(source)
    buffer = RBS::Buffer.new(name: 'base.rb', content: source)
    inline = RBS::InlineParser.parse(buffer, Prism.parse(source))
    env = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)

    env.add_source(RBS::Source::Ruby.new(inline.buffer, inline.prism_result, inline.declarations, inline.diagnostics))
    [inline, env.resolve_type_names]
  end

  it 'routes `class_methods do` definitions into nested `ClassMethods` instead of instance side' do
    inline, env = resolve_concern(concern_source)
    builder = RBS::DefinitionBuilder.new(env:)
    instance_methods = builder.build_instance(RBS::TypeName.parse('::Searches::Base')).methods
    class_methods = builder.build_instance(RBS::TypeName.parse('::Searches::Base::ClassMethods')).methods

    expect(inline.diagnostics).to be_empty
    expect(instance_methods.fetch(:call).method_types.map(&:to_s)).to eq(['() -> ::Array[::String]'])
    expect(class_methods.fetch(:call).method_types.map(&:to_s)).to eq(['(::String term) -> ::Array[::String]'])
  end

  it 'leaves `class_methods` blocks untouched when not an ActiveSupport::Concern or when disabled' do
    plain = "module Plain\n  class_methods do\n    # @rbs () -> ::Integer\n    def count = 1\n  end\nend\n"
    _, env = resolve_concern(plain)
    expect(env.constant_entry(RBS::TypeName.parse('::Plain::ClassMethods'))).to be_nil

    with_fixture({}, "signature_paths: [app]\nsteep:\n  concern_class_methods: false\n") do |root|
      SteepKit::Config.load(root:)
      _, disabled = resolve_concern(concern_source)
      expect(disabled.constant_entry(RBS::TypeName.parse('::Searches::Base::ClassMethods'))).to be_nil
    end
  end

  it 'auto-infers extend ClassMethods for includers and transitive concerns without YAML config' do
    _, env = resolve_concern(transitive_concern_source)
    singleton = RBS::DefinitionBuilder.new(env:).build_singleton(RBS::TypeName.parse('::SearchJob'))

    expect(singleton.methods.fetch(:call).method_types.map(&:to_s)).to eq(['(::String term) -> ::Array[::String]'])
    expect(singleton.methods.fetch(:audit_count).method_types.map(&:to_s)).to eq(['() -> ::Integer'])
  end

  it 'typechecks checked `class_methods do` bodies in the ClassMethods module context' do
    stdout, stderr, status = run_steep(checked_concern_source)
    expect(status.exitstatus).to eq(0), stdout + stderr

    bad_stdout, _, bad_status = run_steep(checked_concern_source.sub('build_key(key)', '123'))
    expect(bad_status.exitstatus).to eq(1)
    expect(bad_stdout).to include('Ruby::MethodBodyTypeMismatch')
  end
end
