RSpec.describe SteepKit::DynamicSuperclasses do
  def parse(source)
    RBS::InlineParser.parse(RBS::Buffer.new(name: 'entry.rb', content: source), Prism.parse(source))
  end

  let(:source) do
    <<~RUBY
      class Entry < Engine.record_base
        # @rbs () -> String
        def label
        end
      end

      class Entry::Item < ::Engine.record_base
      end
    RUBY
  end

  context 'when the superclass call is configured' do
    before { SteepKit::Conventions.install(SteepKit::Conventions.parse(superclasses: { 'Engine.record_base' => 'ApplicationRecord' })) }

    it 'reads the call as the configured class and keeps the class body typed' do
      result = parse(source)

      expect(result.declarations.map { |declaration| declaration.super_class.name.to_s }).to eq(['::ApplicationRecord', '::ApplicationRecord'])
      expect(result.diagnostics).to be_empty
      expect(result.declarations.first.members.map(&:name)).to eq([:label])
    end
  end

  context 'when the superclass call is not configured' do
    it 'reports the non-constant superclass, as upstream does' do
      result = parse(source)

      expect(result.declarations.map(&:super_class)).to eq([nil, nil])
      expect(result.diagnostics.map { |diagnostic| diagnostic.class.name.split('::').last }).to eq(%w[NonConstantSuperClassName NonConstantSuperClassName])
    end
  end
end
