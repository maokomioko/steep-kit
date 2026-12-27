RSpec.describe SteepKit::ExtendSelf do
  def parse_inline(source)
    buffer = RBS::Buffer.new(name: 'example.rb', content: source)
    RBS::InlineParser.parse(buffer, Prism.parse(source))
  end

  let(:source) do
    <<~RUBY
      module Billing
        module Tax
          extend self

          # @rbs (::Integer cents) -> ::Integer
          def compute(cents) = cents
        end
      end
    RUBY
  end

  it 'resolves `extend self` to the enclosing module without diagnostics and exposes singleton methods' do
    result = parse_inline(source)
    expect(result.diagnostics).to be_empty

    env = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
    env.add_source(RBS::Source::Ruby.new(result.buffer, result.prism_result, result.declarations, result.diagnostics))
    singleton = RBS::DefinitionBuilder.new(env: env.resolve_type_names).build_singleton(RBS::TypeName.parse('::Billing::Tax'))
    expect(singleton.methods.fetch(:compute).method_types.map(&:to_s)).to eq(['(::Integer cents) -> ::Integer'])
  end

  it 'still honours `# @rbs skip` above `extend self` and respects steep.extend_self: false' do
    skipped = parse_inline("module Foo\n  # @rbs skip\n  extend self\nend\n")
    expect(skipped.diagnostics).to be_empty

    with_fixture({}, "signature_paths: [app]\nsteep:\n  extend_self: false\n") do |root|
      SteepKit::Config.load(root:)
      disabled = parse_inline("module Foo\n  extend self\nend\n")
      expect(disabled.diagnostics.map(&:class)).to include(RBS::InlineParser::Diagnostic::MixinNonConstantModule)
    end
  end
end
