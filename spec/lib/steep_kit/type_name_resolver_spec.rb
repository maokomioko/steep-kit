require 'steep'
require 'steep_kit/type_name_resolver'

RSpec.describe SteepKit::TypeNameResolver do
  let(:checker) { checker_for(environment_with("module Shop\n  class Item\n  end\nend\n")) }

  before { described_class.install! }

  def checker_for(environment)
    builder = RBS::DefinitionBuilder.new(env: environment.resolve_type_names)
    factory = Steep::AST::Types::Factory.new(builder:)

    Steep::Subtyping::Check.new(builder: Steep::Interface::Builder.new(factory, implicitly_returns_nil: false))
  end

  def environment_with(signature)
    environment = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
    buffer = RBS::Buffer.new(name: 'example.rbs', content: signature)
    _, directives, declarations = RBS::Parser.parse_signature(buffer)

    environment.add_source(RBS::Source::RBS.new(buffer, directives, declarations))
    environment
  end

  def assertion_type(source, checker, context: nil, variables: [])
    buffer = RBS::Buffer.new(name: 'example.rb', content: source)
    location = RBS::Location.new(buffer, 0, source.size)

    Steep::AST::Node::TypeAssertion.new(location).rbs_type(context, checker, variables)&.to_s
  end

  describe '#rbs_type' do
    it 'shares the factory resolver across validators and assertions' do
      resolver = checker.factory.type_name_resolver
      validators = Array.new(2) { Steep::Signature::Validator.new(checker:) }
      allow(RBS::Resolver::TypeNameResolver).to receive(:build).and_call_original

      expect(validators.map(&:type_name_resolver)).to all(equal(resolver))
      expect(assertion_type(': Shop::Item', checker)).to eq('::Shop::Item')
      expect(RBS::Resolver::TypeNameResolver).not_to have_received(:build)
    end

    it 'resolves lexical names, preserves type variables, and reports invalid assertion syntax' do
      lexical_context = [nil, RBS::TypeName.parse('::Shop')]

      expect(assertion_type(': Item', checker, context: lexical_context)).to eq('::Shop::Item')
      expect(assertion_type(': Array[A]', checker, variables: [:A])).to eq('::Array[A]')
      expect(assertion_type(': Missing', checker)).to eq('::Missing')
      expect(assertion_type(': ', checker)).to be_nil
      expect { assertion_type(': Array[', checker) }.to raise_error(RBS::ParsingError)
    end
  end
end
