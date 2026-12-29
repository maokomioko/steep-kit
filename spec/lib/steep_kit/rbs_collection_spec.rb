RSpec.describe SteepKit::RbsCollection do
  let(:root) { Pathname(Dir.mktmpdir) }

  after { FileUtils.remove_entry(root) if root.exist? }

  def write_collection(lockfile: "---\npath: \".gem_rbs_collection\"\n", config: "sources: []\npath: .gem_rbs_collection\n")
    root.join('rbs_collection.yaml').write(config)
    root.join('rbs_collection.lock.yaml').write(lockfile) if lockfile
  end

  def local_lockfile(gems)
    entries = gems.map do |name, version|
      "- name: #{name}\n  version: '#{version}'\n  source:\n    type: local\n    path: local_sigs\n"
    end

    "---\npath: \".gem_rbs_collection\"\ngems:\n#{entries.join}"
  end

  def write_local_gem(name, version)
    directory = root.join('local_sigs', name, version)
    directory.mkpath
    directory.join("#{name}.rbs").write("class #{name.capitalize}\nend\n")
  end

  def run
    stdout = StringIO.new
    described_class.new(root:, stdout:).run
    stdout.string
  end

  describe '#run' do
    it 'skips repositories without rbs_collection.yaml' do
      expect(run).to eq('')
      expect(root.join('.gem_rbs_collection')).not_to exist
    end

    it 'installs from the lockfile, then stays quiet while complete' do
      write_local_gem('foo', '1.0')
      write_collection(lockfile: local_lockfile('foo' => '1.0'))

      expect(run).to include('Installing foo:1.0', 'rbs-collection: installed from rbs_collection.lock.yaml')
      expect(root.join('.gem_rbs_collection/foo/1.0')).to be_symlink
      expect(run).to eq("rbs-collection: up to date\n")
    end

    it 'reinstalls a locked gem removed out of band' do
      write_local_gem('foo', '1.0')
      write_collection(lockfile: local_lockfile('foo' => '1.0'))
      run
      root.join('.gem_rbs_collection/foo/1.0').delete

      expect(run).to include('Installing foo:1.0', 'rbs-collection: installed from rbs_collection.lock.yaml')
    end

    it 'fails when a source lacks a locked gem, when lockfile is unusable, or when lockfile is missing' do
      write_collection(lockfile: local_lockfile('foo' => '1.0'))
      expect { run }.to raise_error(SteepKit::Error, /incomplete after install/)

      write_collection(lockfile: "---\npath: \".gem_rbs_collection\"\ngems:\n- name: x\n  version: '1'\n  source:\n    type: bogus\n")
      expect { run }.to raise_error(SteepKit::Error, /is unusable/)

      root.join('rbs_collection.lock.yaml').delete
      expect { run }.to raise_error(SteepKit::Error, /lockfile is missing/)
    end

    it 'clears GIT_* hook environment variables while running and restores them afterward' do
      write_local_gem('foo', '1.0')
      write_collection(lockfile: local_lockfile('foo' => '1.0'))
      observed = :unset
      allow_any_instance_of(RBS::Collection::Installer).to receive(:install_from_lockfile).and_wrap_original do |orig| # rubocop:disable RSpec/AnyInstance
        observed = ENV.fetch('GIT_DIR', nil)
        orig.call
      end
      ENV['GIT_DIR'] = '/tmp/hook.git'
      run
      expect([observed, ENV.delete('GIT_DIR')]).to eq([nil, '/tmp/hook.git'])
    end
  end
end
