RSpec.describe SteepKit::LiteralInference do
  def type_for(source)
    node = Prism.parse(source).value.statements.body.first
    described_class.new.type_for(node)
  end

  describe '#type_for' do
    it 'types symbol-keyed hash literals as records with per-key precision' do
      expect(type_for("{ draft: 'draft', pending: 'pending' }.freeze"))
        .to eq('{ draft: ::String, pending: ::String }')
      expect(type_for('{ max: 2, interval: 0.05, verbose: true }.freeze'))
        .to eq('{ max: ::Integer, interval: ::Float, verbose: bool }')
    end

    it 'degrades computed leaves to untyped, recurses into nested hashes, and collapses duplicates last-wins' do
      expect(type_for('{ max: 2, exceptions: Net::ReadTimeout }.freeze'))
        .to eq('{ max: ::Integer, exceptions: untyped }')
      expect(type_for('{ locality: { radius: 25.0 }, default: { radius: 1.5 } }.freeze'))
        .to eq('{ locality: { radius: ::Float }, default: { radius: ::Float } }')
      expect(type_for("{ a: 1, a: 'late' }")).to eq('{ a: ::String }')
    end

    it 'falls back to generic hashes for non-identifier symbols, strings, and integers' do
      expect(type_for('{ :"x-y" => 1, :z => 2 }.freeze')).to eq('::Hash[::Symbol, ::Integer]')
      expect(type_for("{ 'a' => 1, 'b' => 2 }.freeze")).to eq('::Hash[::String, ::Integer]')
      expect(type_for("{ 1 => 'x', 2 => 'y' }")).to eq('::Hash[::Integer, ::String]')
    end
  end
end
