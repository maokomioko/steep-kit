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
end
