RSpec.describe SteepKit::OutputPlan do
  after { FileUtils.remove_entry(root) if root.exist? }

  let(:root) { Pathname(Dir.mktmpdir) }
  let(:outputs) do
    {
      'sig/projected/app/changed.rbs' => "class Changed\nend\n",
      'sig/projected/app/missing.rbs' => "class Missing\nend\n"
    }
  end
  let(:plan) { described_class.new(root:, outputs:) }

  def write_repo_file(path, content)
    absolute_path = root.join(path)
    FileUtils.mkdir_p(absolute_path.dirname)
    File.write(absolute_path, content)
    absolute_path
  end

  describe '#check!' do
    before do
      write_repo_file('sig/projected/app/changed.rbs', "class Previous\nend\n")
      write_repo_file('sig/projected/app/stale.rbs', "class Stale\nend\n")
    end

    it 'raises a descriptive stale error without applying changes' do
      expect { plan.check! }.to raise_error(described_class::StaleError) do |error|
        expect(error.message).to include('changed: sig/projected/app/changed.rbs', 'missing: sig/projected/app/missing.rbs', 'stale: sig/projected/app/stale.rbs')
      end
      expect(root.join('sig/projected/app/changed.rbs').read).to eq("class Previous\nend\n")
      expect(root.join('sig/projected/app/missing.rbs')).not_to exist
    end

    it 'returns an empty change set when up to date' do
      root.join('sig/projected/app/stale.rbs').delete
      current = described_class.new(root:, outputs: { 'sig/projected/app/changed.rbs' => "class Previous\nend\n" })

      expect(current.check!).to be_empty
    end

    it 'supports custom output_root directories' do
      custom = described_class.new(root:, outputs: { 'rbs/out/a.rbs' => "class A\nend\n" }, output_root: 'rbs/out')
      custom.write!

      expect(root.join('rbs/out/a.rbs').read).to eq("class A\nend\n")
    end
  end

  describe '#write!' do
    let(:unchanged_path) { 'sig/projected/app/unchanged.rbs' }
    let(:unchanged_content) { "# Generated — do not edit.\nclass Unchanged\nend\n" }
    let(:outputs) { super().merge(unchanged_path => unchanged_content) }

    before do
      write_repo_file('sig/projected/app/changed.rbs', "class Previous\nend\n")
      write_repo_file('sig/projected/app/stale.rbs', "class Stale\nend\n")
      write_repo_file(unchanged_path, unchanged_content)
      timestamp = Time.at(1_600_000_000).utc
      File.utime(timestamp, timestamp, root.join(unchanged_path))
    end

    it 'atomically replaces changed files, leaves unchanged mtimes intact, and deletes stale files' do
      unchanged_mtime = root.join(unchanged_path).mtime
      result = plan.write!

      expect(root.join('sig/projected/app/changed.rbs').read).to eq(outputs['sig/projected/app/changed.rbs'])
      expect(root.join('sig/projected/app/missing.rbs').read).to eq(outputs['sig/projected/app/missing.rbs'])
      expect(root.join('sig/projected/app/stale.rbs')).not_to exist
      expect(root.join(unchanged_path).mtime).to eq(unchanged_mtime)
      expect(result.write_paths).to eq(['sig/projected/app/changed.rbs', 'sig/projected/app/missing.rbs'])
      expect(result.stale_paths).to eq(['sig/projected/app/stale.rbs'])
    end

    it 'stages writes as non-.rbs dotfiles and yields before writing' do
      staged = []
      allow(File).to receive(:rename).and_wrap_original do |rename, source, target|
        staged << File.basename(source)
        rename.call(source, target)
      end

      plan.write!
      expect(staged).to all(start_with('.steep-kit-').and(end_with('.tmp')))
    end
  end

  describe '.new' do
    it 'rejects malformed paths and escaping symlinks' do
      build = ->(outputs) { described_class.new(root:, outputs:) }

      expect { build.call('sig/projected/a.rbs' => 42) }.to raise_error(SteepKit::Error, /must be a String/)
      expect { build.call('/absolute/a.rbs' => '') }.to raise_error(SteepKit::Error, /must be repo-relative/)
      expect { build.call('sig/projected/a.txt' => '') }.to raise_error(SteepKit::Error, /must end in \.rbs/)
      expect { build.call('../escaped.rbs' => '') }.to raise_error(SteepKit::Error, /escapes repository root/)
      expect { build.call('sig/other/a.rbs' => '') }.to raise_error(SteepKit::Error, %r{must be under sig/projected})
    end
  end
end
