RSpec.describe SteepKit::Boundaries::YamlScanner do
  def yaml_config(files: ['config/*.yml'], keys: %w[job worker])
    <<~YAML
      #{boundaries_config.chomp}
        yaml_references:
          - files: #{files.inspect}
            keys: #{keys.inspect}
    YAML
  end

  def yaml_refs(yaml, path: 'config/jobs.yml', files: shop_files, config: yaml_config)
    analysis = analyze_boundaries(files.merge(path => yaml), config:)
    raise "Unexpected boundary errors: #{analysis.errors.join('; ')}" if analysis.errors.any?

    analysis.references.select { |reference| reference.kind == :yaml }.map { |reference| "#{reference.path}:#{reference.line} #{reference.constant}" }
  end

  describe 'settings' do
    def build(yaml_references)
      SteepKit::Config.new(root: Pathname('.'), signature_paths: ['app'], boundaries: { packages: ['packs/*'], sources: ['app/**/*.rb'], yaml_references: })
    end

    let(:valid) { { files: ['config/*.yml'], keys: ['job'] } }

    it 'defaults to an empty frozen list' do
      config = SteepKit::Config.new(root: Pathname('.'), signature_paths: ['app'], boundaries: { packages: ['packs/*'], sources: ['app/**/*.rb'] })

      expect(config.boundaries.yaml_references).to eq([])
      expect(config.boundaries.yaml_references).to be_frozen
    end

    it 'accepts entries with files and keys' do
      entries = build([{ files: ['./config/*_jobs.yml'], keys: %w[job worker] }]).boundaries.yaml_references

      expect(entries.map { |entry| [entry.files, entry.keys] }).to eq([[['config/*_jobs.yml'], %w[job worker]]])
      expect(entries).to be_frozen
      expect(entries.first).to be_frozen
      expect(entries.first).to eq(build([{ files: ['config/*_jobs.yml'], keys: %w[job worker] }]).boundaries.yaml_references.first)
    end

    it 'rejects a malformed list or entry' do
      expect { build('x') }.to raise_error(SteepKit::Error, /boundaries.yaml_references must be an array/)
      expect { build(['x']) }.to raise_error(SteepKit::Error, /boundaries.yaml_references entries must be mappings/)
      expect { build([valid.merge(other: 1)]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references entries have unknown keys: other/)
      expect { build([valid.except(:files)]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references entries need files and keys \(missing: files\)/)
      expect { build([valid.except(:keys)]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references entries need files and keys \(missing: keys\)/)
    end

    it 'rejects malformed files' do
      expect { build([valid.merge(files: 'a.yml')]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.files must be an array/)
      expect { build([valid.merge(files: [])]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.files must not be empty/)
      expect { build([valid.merge(files: [''])]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.files entries must be non-empty strings/)
      expect { build([valid.merge(files: ['/abs.yml'])]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.files entries must be relative/)
      expect { build([valid.merge(files: ['../a.yml'])]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.files entries must stay inside/)
    end

    it 'rejects malformed keys' do
      expect { build([valid.merge(keys: 'job')]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.keys must be an array/)
      expect { build([valid.merge(keys: [])]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.keys must not be empty/)
      expect { build([valid.merge(keys: [''])]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.keys entries must be non-empty strings/)
      expect { build([valid.merge(keys: [:job])]) }.to raise_error(SteepKit::Error, /boundaries.yaml_references.keys entries must be non-empty strings/)
    end
  end

  describe 'discovery' do
    it 'reports a pattern that matches no file' do
      expect(boundary_errors(base_files, config: yaml_config)).to eq(['boundaries.yaml_references config/*.yml matches no file (fix or remove the pattern)'])
    end

    it 'does not count a directory as a match' do
      errors = boundary_errors(base_files.merge('config/dir.yml/keep.txt' => 'x'), config: yaml_config)

      expect(errors).to eq(['boundaries.yaml_references config/*.yml matches no file (fix or remove the pattern)'])
    end

    it 'reports a symlink that leaves the repository' do
      analysis = analyze_after(base_files.merge('config/jobs.yml' => "job: Widget\n"), config: yaml_config) do |root|
        Dir.mktmpdir do |outside|
          File.write(File.join(outside, 'x.yml'), "job: Widget\n")
          root.join('config/out.yml').make_symlink(File.join(outside, 'x.yml'))
        end
      end

      expect(analysis.errors).to eq(['config/out.yml: is not a readable file'])
    end

    it 'does not apply exclude' do
      config = <<~YAML
        #{boundaries_config.chomp}
          exclude: ['config/**']
          yaml_references:
            - files: ['config/*.yml']
              keys: [job]
      YAML

      expect(yaml_refs("job: Widget\n", path: 'config/jobs.yml', config:)).to eq(['config/jobs.yml:1 Widget'])
    end
  end

  describe 'parsing' do
    it 'reports a syntax error with the file and line and stops judging' do
      files = base_files.merge('packs/a/models/mine.rb' => "class Mine\n  Secret\nend\n")
      analysis = analyze_boundaries(files.merge('config/jobs.yml' => "job: Widget\nbad: [1\n"), config: yaml_config)

      expect(analysis.errors.size).to eq(1)
      expect(analysis.errors.first).to match(%r{\Aconfig/jobs\.yml:2: syntax error: })
      expect(analysis.references).to be_empty
      expect(analysis.violations).to be_empty
    end

    it 'yields no references for an empty file or document' do
      expect(yaml_refs('')).to eq([])
      expect(yaml_refs("---\n")).to eq([])
      expect(yaml_refs("# nothing\n")).to eq([])
    end

    it 'reads mappings at any depth' do
      yaml = <<~YAML
        schedule:
          nightly:
            job: Widget
          list:
            - name: x
              worker: Shop::Thing
      YAML

      expect(yaml_refs(yaml)).to eq(['config/jobs.yml:3 Widget', 'config/jobs.yml:6 Shop::Thing'])
    end

    it 'reads each scalar of a sequence value' do
      expect(yaml_refs("job:\n  - Widget\n  - Shop::Thing\n  - 3\n")).to eq(['config/jobs.yml:2 Widget', 'config/jobs.yml:3 Shop::Thing'])
    end

    it 'reads quoted and :: prefixed names' do
      yaml = "job: \"Widget\"\nworker: '::Shop::Thing'\nother: ::Widget\n"

      expect(yaml_refs(yaml)).to eq(['config/jobs.yml:1 Widget', 'config/jobs.yml:2 Shop::Thing'])
    end

    it 'ignores values that are not constant paths' do
      yaml = <<~YAML
        job: widget
        worker: Widget.call
      YAML
      other = "job: Widget Secret\nworker: 12\n"

      expect(yaml_refs(yaml)).to eq([])
      expect(yaml_refs(other, path: 'config/other.yml')).to eq([])
      expect(yaml_refs("job:\n  nested: Widget\nworker: ~\n")).to eq([])
      expect(yaml_refs("job: |\n  Widget\n")).to eq([])
    end

    it 'does not follow aliases' do
      yaml = "base: &base\n  Widget\njob: *base\nlist:\n  - &x\n    worker: Shop::Thing\n  - *x\n"

      expect(yaml_refs(yaml)).to eq(['config/jobs.yml:6 Shop::Thing'])
    end

    it 'reads every document of a file' do
      yaml = "job: Widget\n---\nworker: Shop::Thing\n"

      expect(yaml_refs(yaml)).to eq(['config/jobs.yml:1 Widget', 'config/jobs.yml:3 Shop::Thing'])
    end

    it 'reports the line of a reference deep in the file' do
      yaml = "#{"# filler\n" * 40}a:\n  b:\n    c:\n      job: Widget\n"

      expect(yaml_refs(yaml)).to eq(['config/jobs.yml:44 Widget'])
    end

    it 'reports a reference once when two entries match the same file' do
      config = <<~YAML
        #{boundaries_config.chomp}
          yaml_references:
            - files: ['config/*.yml']
              keys: [job]
            - files: ['config/jobs.yml']
              keys: [job, worker]
      YAML

      expect(yaml_refs("job: Widget\nworker: Shop::Thing\n", config:)).to eq(['config/jobs.yml:1 Widget', 'config/jobs.yml:2 Shop::Thing'])
    end

    it 'matches keys exactly and case-sensitively' do
      expect(yaml_refs("Job: Widget\njobs: Widget\njob_name: Widget\nmy_job: Widget\njob: Shop::Thing\n")).to eq(['config/jobs.yml:5 Shop::Thing'])
    end

    it 'visits a mapping nested inside a sequence value of a matching key' do
      expect(yaml_refs("job:\n  - Widget\n  - worker: Shop::Thing\n")).to eq(['config/jobs.yml:2 Widget', 'config/jobs.yml:3 Shop::Thing'])
    end

    it 'ignores alias keys and complex keys' do
      yaml = "k: &k job\n*k : Widget\n? [job]\n: Widget\n? {job: x}\n: Widget\njob: Shop::Thing\n"

      expect(yaml_refs(yaml)).to eq(['config/jobs.yml:7 Shop::Thing'])
    end

    it 'reads every pattern of an entry' do
      config = yaml_config(files: ['config/a.yml', 'config/b.yml'], keys: ['job'])
      analysis = analyze_boundaries(shop_files.merge('config/a.yml' => "job: Widget\n", 'config/b.yml' => "job: Shop::Thing\n"), config:)

      expect(analysis.references.select { |reference| reference.kind == :yaml }.map(&:path)).to eq(%w[config/a.yml config/b.yml])
    end

    it 'reads a symlinked YAML once under the real path when both match' do
      analysis = analyze_after(shop_files.merge('config/ok.yml' => "job: Widget\n"), config: yaml_config) { |root| root.join('config/l.yml').make_symlink('ok.yml') }

      expect(analysis.errors).to eq([])
      expect(analysis.references.select { |reference| reference.kind == :yaml }.map(&:path)).to eq(['config/ok.yml'])
    end

    it 'reads a symlinked YAML under the link path when its target is not matched' do
      config = yaml_config(files: ['config/l.yml'])
      analysis = analyze_after(shop_files.merge('config/ok.yml' => "job: Widget\n"), config:) { |root| root.join('config/l.yml').make_symlink('ok.yml') }

      expect(analysis.references.select { |reference| reference.kind == :yaml }.map(&:path)).to eq(['config/l.yml'])
    end

    it 'reports an invalid UTF-8 file as an error without references' do
      analysis = analyze_boundaries(shop_files.merge('config/j.yml' => "job: Widget\n\xFF".b), config: yaml_config)

      expect(analysis.errors).to eq(['config/j.yml: invalid UTF-8'])
      expect(analysis.references).to be_empty
    end

    it 'reports an unreadable file as an error without references' do
      skip 'root ignores file modes' if Process.uid.zero?
      analysis = analyze_after(shop_files.merge('config/j.yml' => "job: Widget\n"), config: yaml_config) { |root| root.join('config/j.yml').chmod(0) }

      expect(analysis.errors).to match([%r{\Aconfig/j\.yml: cannot read}])
      expect(analysis.references).to be_empty
    end

    it 'reports a syntax error once when two entries match the same file' do
      config = <<~YAML
        #{boundaries_config.chomp}
          yaml_references:
            - files: ['config/*.yml']
              keys: [job]
            - files: ['config/jobs.yml']
              keys: [worker]
      YAML

      expect(boundary_errors(shop_files.merge('config/jobs.yml' => "bad: [1\n"), config:).size).to eq(1)
    end

    it 'counts only text that is a whole constant path' do
      scanner = described_class.new(root: Pathname('.'))
      names = ->(yaml) { Dir.mktmpdir { |dir| Pathname(dir).join('x.yml').write(yaml) && described_class.new(root: Pathname(dir)).call('x.yml', ['job']).first.map(&:last) } }

      expect(scanner).to be_a(described_class)
      expect(names.call("job: |\n  Widget\n")).to eq([])
      expect(names.call("job: 'Widget '\n")).to eq([])
      expect(names.call("job: wIdget\n")).to eq([])
      expect(names.call("job: Shop::Thing\n")).to eq(['Shop::Thing'])
    end

    it 'ignores a name that resolves to no owned constant' do
      expect(yaml_refs("job: Nowhere::Missing\n")).to eq([])
    end
  end

  describe 'judging' do
    def violations(yaml, path:, files: shop_files)
      boundary_violations(files.merge(path => yaml), config: yaml_config(files: ['{config,packs}/**/*.yml']))
    end

    it 'reports a host YAML naming a private constant' do
      expect(violations("job: Secret\n", path: 'config/jobs.yml')).to eq(['config/jobs.yml:1: Secret is private to packs/b (packs/b/models/secret.rb)'])
    end

    it 'reports a host YAML naming a constant of a package not visible to the host' do
      files = shop_files.merge('packs/b/package.yml' => manifest(visible_to: ['packs/a']))

      expect(violations("job: Widget\n", path: 'config/jobs.yml', files:)).to eq(['config/jobs.yml:1: Widget belongs to packs/b, which is not visible to the host'])
    end

    it 'reports a package YAML naming a public constant of an undeclared package' do
      files = shop_files.merge('packs/a/package.yml' => manifest)

      expect(violations("job: Widget\n", path: 'packs/a/config/jobs.yml', files:)).to eq(['packs/a/config/jobs.yml:1: Widget belongs to packs/b, which packs/a does not depend on'])
    end

    it 'allows a package YAML naming a public constant of a declared package' do
      expect(violations("job: Widget\n", path: 'packs/a/config/jobs.yml')).to eq([])
    end

    it 'reports a package YAML naming a host constant' do
      expect(violations("job: HostBase\n", path: 'packs/a/config/jobs.yml')).to eq(['packs/a/config/jobs.yml:1: HostBase belongs to the host, which packages cannot reference'])
    end

    it 'judges a YAML under a nested package directory as the nested package' do
      files = shop_files.merge('packs/a/inner/package.yml' => manifest, 'packs/a/inner/models/inner_base.rb' => "class InnerBase\nend\n")
      config = yaml_config(files: ['packs/**/*.yml']).sub('packages: [packs/*]', 'packages: [packs/*, packs/a/inner]')

      message = 'packs/a/inner/config/j.yml:1: Widget belongs to packs/b, which packs/a/inner does not depend on'

      expect(boundary_violations(files.merge('packs/a/inner/config/j.yml' => "job: Widget\n"), config:)).to eq([message])
      expect(boundary_violations(files.merge('packs/a/config/j.yml' => "job: Widget\n"), config:)).to eq([])
    end

    it 'never lets a YAML file own a constant' do
      files = base_files.merge('packs/a/config/widget.yml' => "job: Widget\n")

      expect(analyze_boundaries(files, config: yaml_config(files: ['packs/a/config/*.yml'])).files).not_to include('packs/a/config/widget.yml')
    end
  end

  describe 'output' do
    it 'prints the violation and exits 1' do
      status, stdout, stderr = run_boundaries(base_files.merge('config/jobs.yml' => "x:\n  job: Secret\n"), config: yaml_config)

      expect(status).to eq(1)
      expect(stdout).to be_empty
      expect(stderr).to eq("lint-boundaries: 1 violation(s):\n  config/jobs.yml:2: Secret is private to packs/b (packs/b/models/secret.rb)\n")
    end

    it 'counts the reference on a clean run' do
      status, stdout, stderr = run_boundaries(base_files.merge('packs/a/config/jobs.yml' => "job: Widget\n"), config: yaml_config(files: ['packs/a/config/*.yml']))

      expect(status).to eq(0)
      expect(stdout).to eq("lint-boundaries: 1 cross-package references respect the boundaries of 2 packages\n")
      expect(stderr).to be_empty
    end

    it 'lists the reference with kind :yaml in the analysis' do
      analysis = analyze_boundaries(base_files.merge('packs/a/config/jobs.yml' => "job: Widget\n"), config: yaml_config(files: ['packs/a/config/*.yml']))
      reference = analysis.references.find { |found| found.kind == :yaml }

      expect(reference).to have_attributes(path: 'packs/a/config/jobs.yml', line: 1, constant: 'Widget', from: 'packs/a', to: 'packs/b', public?: true)
      expect(analysis.cross_package_references).to include(reference)
    end
  end
end
