RSpec.describe SteepKit::Generate do
  include_context 'with a steep-kit fixture'

  let(:fixture_config) { "signature_paths: [app]\nprojections:\n  attr_json: true\n" }
  let(:files) { { 'app/a.rb' => "class A\n  attr_json :name, :string\nend\n" } }
  let(:generator) { described_class.new(config: SteepKit::Config.load(root:)) }

  def outputs(root)
    root.join('sig/projected').glob('**/*.rbs').to_h { |path| [path.relative_path_from(root).to_s, path.read] }
  end

  def cold_outputs(root)
    with_fixture({}, fixture_config) do |cold|
      %w[app sig].each { |path| FileUtils.cp_r(root.join(path), cold) if root.join(path).exist? }
      described_class.new(config: SteepKit::Config.load(root: cold)).call
      outputs(cold)
    end
  end

  describe '#call' do
    before { generator.call }

    context 'with a changed source' do
      let(:files) do
        {
          'app/a.rb' => "class A\n  attr_json :name, :string\nend\n",
          'app/b.rb' => "class B\n  attr_json :name, :string\nend\n"
        }
      end

      before do
        root.join('app/a.rb').write("class A\n  attr_json :count, :integer\nend\n")
        allow(File).to receive(:binread).and_call_original
      end

      it 'regenerates the source without rereading unrelated Ruby sources' do
        generator.call(changes: [root.join('app/a.rb').to_s])

        expect(File).not_to have_received(:binread).with(root.join('app/b.rb'))
        expect(outputs(root)).to eq(cold_outputs(root))
      end
    end

    context 'when the last generated member is removed' do
      before { root.join('app/a.rb').write("class A\nend\n") }

      it 'removes the projection' do
        generator.call(changes: ['app/a.rb'])

        expect(outputs(root)).to eq({})
        expect(outputs(root)).to eq(cold_outputs(root))
      end
    end

    context 'when another file adds an explicit override' do
      let(:files) do
        {
          'app/model.rb' => "class Model\n  attr_json :name, :string\nend\n",
          'app/reopening.rb' => "class Model\nend\n"
        }
      end

      before { root.join('app/reopening.rb').write("class Model\n  # @rbs () -> String\n  def name = 'override'\nend\n") }

      it 'invalidates the generated accessor in the same class' do
        generator.call(changes: ['app/reopening.rb'])

        expect(root.join('sig/projected/app/model.rbs').read).not_to include('def name:')
        expect(outputs(root)).to eq(cold_outputs(root))
      end
    end

    context 'when handwritten RBS changes' do
      let(:files) do
        {
          'app/child.rb' => "class Parent::Child\n  attr_json :name, :string\nend\n",
          'sig/handwritten/parent.rbs' => "class Parent\nend\n"
        }
      end

      before { root.join('sig/handwritten/parent.rbs').write("module Parent\nend\n") }

      it 'rebuilds projections with the new namespace kind' do
        generator.call(changes: ['sig/handwritten/parent.rbs'])

        expect(root.join('sig/projected/app/child.rbs').read).to include("module ::Parent\n")
        expect(outputs(root)).to eq(cold_outputs(root))
      end
    end

    context 'when a broken source is later fixed' do
      let!(:outputs_before) { outputs(root) }

      before do
        root.join('app/a.rb').write("class A\n")
        begin
          generator.call(changes: ['app/a.rb'])
        rescue SteepKit::SourceError
          nil
        end
        root.join('app/a.rb').write("class A\n  attr_json :count, :integer\nend\n")
      end

      it 'recovers and matches a cold run' do
        expect(outputs_before.keys).to eq(['sig/projected/app/a.rbs'])
        generator.call(changes: ['app/a.rb'])

        expect(outputs(root)).to eq(cold_outputs(root))
      end
    end
  end
end
