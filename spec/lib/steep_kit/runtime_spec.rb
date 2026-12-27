require 'steep_kit/runtime'

RSpec.describe SteepKit::Runtime do
  describe SteepKit::Runtime::Explainer do
    let(:explainer) { described_class.new }
    let(:env) { RBS::Environment.from_loader(RBS::EnvironmentLoader.new).resolve_type_names }
    let(:builder) { RBS::DefinitionBuilder.new(env:) }
    let(:check) { RBS::Test::TypeCheck.new(self_class: Object, instance_class: Object, class_class: Object, builder:, sample_size: 100, unchecked_classes: []) }

    it 'pinpoints nested record and array mismatches' do
      type = RBS::Parser.parse_type('{ items: ::Array[::String] }')
      method_type = RBS::Parser.parse_method_type('() -> untyped')
      error = RBS::Test::Errors::ReturnTypeError.new(klass: Object, method_name: :call, method_type:, type:, value: { items: ['ok', 42] })

      expect(explainer.explain(check, error, nil)).to eq('return[:items][1]: expected `::String`, given Integer 42')
    end
  end

  describe '.install' do
    include_context 'with a steep-kit fixture'

    let(:files) { { 'app/runtime_demo.rb' => "class RuntimeDemo\n  # @rbs (name: String) -> String\n  def greet(name:) = \"hi \#{name}\"\nend\n" } }
    let(:stderr) { StringIO.new }
    let(:demo_class) { Class.new { def greet(name:) = name.is_a?(Integer) ? 99 : "hi #{name}" } }
    let(:log_path) { root.join('tmp/runtime.jsonl').to_s }

    it 'checks inline-typed classes at runtime and supports report mode to JSONL' do
      stub_const('RuntimeDemo', demo_class)
      described_class.install(root:, target: 'RuntimeDemo', mode: 'report', log_path:, stderr:)
      expect(RuntimeDemo.new.greet(name: 'Ada')).to eq('hi Ada')
      RuntimeDemo.new.greet(name: 42)
      entries = File.readlines(log_path).map { |line| JSON.parse(line) }

      expect(entries.map { |entry| [entry['klass'], entry['method'], entry['detail']] }).to include(
        ['RuntimeDemo', 'greet', 'argument: expected `::String`, given Integer 42'],
        ['RuntimeDemo', 'greet', 'return: expected `::String`, given Integer 99']
      )
    end

    it 'raises a clear error when target is missing' do
      expect { described_class.install(root:, target: '', stderr:) }.to raise_error(SteepKit::Error, /RBS_TEST_TARGET/)
    end

    it 'retains frames from packs, slices, and adapters inside the repo root' do
      session = described_class::Session.new(root:, target: 'RuntimeDemo')
      frames = [
        "#{root}/packs/billing/operations/charge.rb:12:in `call'",
        "#{root}/slices/invoicing/services/export.rb:4:in `run'",
        '/gems/rbs-4.2.0/lib/rbs/test.rb:1:in `check`'
      ]

      expect(session.send(:filtered_frames, frames)).to eq(frames.first(2))
    end
  end
end
