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

    it 'infers regex, rational, and complex literals' do
      expect(type_for('/\A\d+\z/i')).to eq('::Regexp')
      expect(type_for('1r')).to eq('::Rational')
      expect(type_for('2i')).to eq('::Complex')
    end

    it 'infers splatted arrays and literal record lookups, values_at, keys, values, and invert' do
      resolver = ->(names, **) { { %w[BASE] => '::Array[::String]', %w[MAP] => '{ a: ::String, b: ::String }' }[names] }
      infer = ->(src) { described_class.new(resolver:).type_for(Prism.parse(src).value.statements.body.first) }

      expect(infer.call("[*BASE, 'c'].freeze")).to eq('::Array[::String]')
      expect(infer.call('MAP[:a]')).to eq('::String')
      expect(infer.call('MAP.values_at(:a, :b).freeze')).to eq('::Array[::String]')
      expect(infer.call('MAP.keys.freeze')).to eq('::Array[::Symbol]')
      expect(infer.call('MAP.values.freeze')).to eq('::Array[::String]')
      expect(infer.call('MAP.invert.freeze')).to eq('::Hash[::String, ::Symbol]')
    end

    it 'infers derived records via slice, except, merge, and double-splat' do
      resolver = ->(names, **) { { %w[MAP] => '{ a: ::String, b: ::Integer, c: bool }', %w[EXTRA] => '{ d: ::Symbol }' }[names] }
      infer = ->(src) { described_class.new(resolver:).type_for(Prism.parse(src).value.statements.body.first) }

      expect(infer.call('MAP.slice(:a, :b).freeze')).to eq('{ a: ::String, b: ::Integer }')
      expect(infer.call('MAP.except(:c).values.freeze')).to eq('::Array[::String | ::Integer]')
      expect(infer.call('MAP.merge(EXTRA, e: 1.5).freeze')).to eq('{ a: ::String, b: ::Integer, c: bool, d: ::Symbol, e: ::Float }')
      expect(infer.call('{ **EXTRA, f: "ok" }.freeze')).to eq('{ d: ::Symbol, f: ::String }')
    end
  end
end
