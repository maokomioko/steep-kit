RSpec.describe SteepKit::Watch do
  include_context 'with a steep-kit fixture'

  let(:fixture_config) { "signature_paths: [app]\nprojections:\n  attr_json: true\n" }
  let(:source) { "class Example\n  attr_json :name, :string\nend\n" }
  let(:files) { { 'app/example.rb' => source } }
  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }
  let(:watch) { described_class.new(config: SteepKit::Config.load(root:), stdout:, stderr:) }
  let(:output) { root.join('sig/projected/app/example.rbs') }

  def generated_trees(root)
    root.join('sig').glob('**/*.rbs').to_h { |path| [path.relative_path_from(root).to_s, path.read] }
  end

  def cold_trees(root)
    with_fixture({}, fixture_config) do |cold|
      FileUtils.cp_r(root.join('app'), cold)
      SteepKit::Generate.new(config: SteepKit::Config.load(root: cold)).call
      generated_trees(cold)
    end
  end

  shared_context 'with a handwritten parent signature' do
    let(:files) do
      {
        'app/example.rb' => "class Parent::Example\n  attr_json :name, :string\nend\n",
        'sig/handwritten/parent.rbs' => "class Parent\nend\n"
      }
    end
  end

  describe '#cycle' do
    it 'regenerates projections and reports counts with timing' do
      watch.cycle

      expect(stdout.string).to match(%r{watch: sig/projected wrote 1 and removed 0 file\(s\) \(\d+\.\ds\)})
      expect(output).to exist
    end

    context 'with a mid-edit parse error' do
      let(:source) { "class Example\n" }

      it 'reports the error and waits for the next change' do
        watch.cycle

        expect(stderr.string).to include('watch: app/example.rb: parse error', 'waiting for the next change')
        expect(stdout.string).to eq('')
        expect(output).not_to exist
      end
    end

    context 'with a changed and a removed source' do
      let(:files) { { 'app/a.rb' => "class A\nend\n", 'app/b.rb' => "class B\nend\n", 'app/c.rb' => "class C\nend\n" } }

      before do
        watch.cycle
        allow(SteepKit::SourceAnalysis).to receive(:new).and_call_original
        root.join('app/b.rb').write("class B\n  attr_json :y, :integer\nend\n")
        root.join('app/a.rb').delete
      end

      it 'reuses unchanged analyses and matches a cold run' do
        watch.cycle

        expect(SteepKit::SourceAnalysis).to have_received(:new).with(root:, path: 'app/b.rb').once
        expect(SteepKit::SourceAnalysis).not_to have_received(:new).with(root:, path: 'app/c.rb')
        expect(generated_trees(root)).to eq(cold_trees(root))
      end
    end

    context 'when a handwritten signature changes between cycles' do
      include_context 'with a handwritten parent signature'

      before do
        watch.cycle
        root.join('sig/handwritten/parent.rbs').write("module Parent\nend\n")
      end

      it 'updates the projected parent kind' do
        watch.cycle

        expect(output.read).to include("module ::Parent\n")
      end
    end
  end

  describe '#run' do
    context 'with a missing configured source path' do
      before { root.join('.steep-kit.yml').write("signature_paths: [app, lib/newpkg]\nchecked_paths: [app]\n") }

      it 'refuses the missing path before watching' do
        expect { watch.run }.to raise_error(SteepKit::Error, 'signature path does not exist: lib/newpkg')
      end
    end

    it 'collapses overlapping parent and child directories when computing watch roots' do
      %w[lib/core/a.rb lib/providers/b.rb lib/providers.rb].each do |rel|
        root.join(rel).tap { |file| file.dirname.mkpath }.write('')
      end
      config = SteepKit::Config.new(root:, signature_paths: %w[lib/core lib/providers lib/providers.rb])

      expect(config.watch_roots).to eq([root.join('lib').to_s])
    end
  end
end
