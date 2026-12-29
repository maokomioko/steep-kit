RSpec.describe SteepKit::Boundaries::YamlReferences do
  let(:job_patterns) { ['packs/*/{public/,}jobs/**/*.rb'] }
  let(:worker_patterns) { ['packs/*/public/workers/**/*.rb'] }
  let(:keys) { { job: job_patterns, worker: worker_patterns } }
  let(:owners) do
    shop_files.merge(
      'packs/b/public/jobs/billing/sync_job.rb' => "module Billing\n  class SyncJob\n  end\nend\n",
      'packs/b/public/workers/billing/purge_worker.rb' => "module Billing\n  class PurgeWorker\n  end\nend\n"
    )
  end
  let(:other_file) { "- worker: Billing::PurgeWorker\n- job: Billing::SyncJob\n" }

  def yaml_config(files: ['config/*.yml'], keys: self.keys, exclude: nil, sources: nil)
    config = boundaries_config
    config = config.sub("sources:\n", "sources:\n    - '#{sources}'\n") if sources
    config = "#{config.chomp}\n  exclude: #{exclude.to_json}\n" if exclude

    "#{config}  yaml_references:\n    - files: #{files.to_json}\n      keys: #{keys.to_json}\n"
  end

  def analyze_yaml(yaml, path: 'config/s.yml', files: owners, config: yaml_config, other: other_file)
    analyze_boundaries(files.merge(path => yaml, 'config/w.yml' => other), config:)
  end

  def yaml_violations(yaml, path: 'config/s.yml', **options)
    analysis = analyze_yaml(yaml, path:, **options)
    raise "Unexpected boundary errors: #{analysis.errors.join('; ')}" if analysis.errors.any?

    analysis.violations.map(&:message).select { |message| message.start_with?("#{path}:") }
  end

  def yaml_errors(yaml, **options)
    analyze_yaml(yaml, **options).errors
  end

  def yaml_references_of(yaml, path: 'config/s.yml', **options)
    analysis = analyze_yaml(yaml, path:, **options)
    raise "Unexpected boundary errors: #{analysis.errors.join('; ')}" if analysis.errors.any?

    analysis.references.select { |reference| reference.path == path }.map { |reference| "#{reference.line} #{reference.constant} -> #{reference.to}" }
  end

  def not_a_path(line, value, key: 'job')
    "config/s.yml:#{line}: #{key}: #{value.inspect} is not a constant path (write it as Billing::Invoice)"
  end

  describe 'settings' do
    def build(yaml_references)
      SteepKit::Config.new(root: Pathname('.'), signature_paths: ['app'], boundaries: { packages: ['packs/*'], sources: ['app/**/*.rb'], yaml_references: })
    end

    let(:valid) { { files: ['config/*.yml'], keys: { job: ['packs/*/jobs/**/*.rb'] } } }

    it 'defaults to an empty frozen list' do
      config = SteepKit::Config.new(root: Pathname('.'), signature_paths: ['app'], boundaries: { packages: ['packs/*'], sources: ['app/**/*.rb'] })

      expect(config.boundaries.yaml_references).to eq([])
      expect(config.boundaries.yaml_references).to be_frozen
    end

    it 'accepts entries with files and a mapping of keys to patterns' do
      entry = { files: ['./config/*_jobs.yml'], keys: { job: ['./packs/*/jobs/**/*.rb'], 'worker' => ['packs/*/workers/**/*.rb', 'packs/*/workers/**/*.rb'] } }
      entries = build([entry]).boundaries.yaml_references

      expect(entries.map { |found| [found.files, found.keys] }).to eq([[['config/*_jobs.yml'], { 'job' => ['packs/*/jobs/**/*.rb'], 'worker' => ['packs/*/workers/**/*.rb'] }]])
      expect(entries).to be_frozen
      expect(entries.first).to be_frozen
      expect(entries.first.keys).to be_frozen
      expect(entries.first.keys.fetch('job')).to be_frozen
      expect(entries.first).to eq(build([entry]).boundaries.yaml_references.first)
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

    it 'rejects the list form of keys with the migration hint' do
      message = "boundaries.yaml_references.keys must be a mapping of key to owner patterns (for example keys: { job: ['packs/*/jobs/**/*.rb'] })"

      expect { build([valid.merge(keys: ['job'])]) }.to raise_error(SteepKit::Error, message)
    end

    it 'rejects keys that are not a non-empty mapping' do
      expect { build([valid.merge(keys: 'job')]) }.to raise_error(SteepKit::Error, 'boundaries.yaml_references.keys must be a mapping of key to owner patterns')
      expect { build([valid.merge(keys: {})]) }.to raise_error(SteepKit::Error, 'boundaries.yaml_references.keys must not be empty')
    end

    it 'rejects a key that is not a non-empty string' do
      expect { build([valid.merge(keys: { '': ['a/*.rb'] })]) }.to raise_error(SteepKit::Error, 'boundaries.yaml_references.keys entries must be non-empty strings')
      expect { build([valid.merge(keys: { 1 => ['a/*.rb'] })]) }.to raise_error(SteepKit::Error, 'boundaries.yaml_references.keys entries must be non-empty strings')
    end

    it 'rejects a key that starts with a colon' do
      message = "boundaries.yaml_references.keys entries must not start with ':' (a symbol-style key such as :job: is matched by job)"

      expect { build([valid.merge(keys: { ':job': ['a/*.rb'] })]) }.to raise_error(SteepKit::Error, message)
    end

    it 'rejects owner patterns that are not a non-empty array' do
      message = 'boundaries.yaml_references.keys.job must be a non-empty array of patterns'

      expect { build([valid.merge(keys: { job: [] })]) }.to raise_error(SteepKit::Error, message)
      expect { build([valid.merge(keys: { job: 'x' })]) }.to raise_error(SteepKit::Error, message)
    end

    it 'checks each owner pattern like a path pattern, labelled with its key' do
      expect do
        build([valid.merge(keys: { job: ['/abs'] })])
      end.to raise_error(SteepKit::Error, 'boundaries.yaml_references.keys.job entries must be relative to the repository root: /abs')
      expect do
        build([valid.merge(keys: { job: ['../x'] })])
      end.to raise_error(SteepKit::Error, 'boundaries.yaml_references.keys.job entries must stay inside the repository root: ../x')
      expect { build([valid.merge(keys: { job: [''] })]) }.to raise_error(SteepKit::Error, 'boundaries.yaml_references.keys.job entries must be non-empty strings')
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
      analysis = analyze_after(owners.merge('config/jobs.yml' => other_file), config: yaml_config) do |root|
        Dir.mktmpdir do |outside|
          File.write(File.join(outside, 'x.yml'), "job: Billing::SyncJob\n")
          root.join('config/out.yml').make_symlink(File.join(outside, 'x.yml'))
        end
      end

      expect(analysis.errors).to eq(['config/out.yml: is not a readable file'])
    end

    it 'reads a symlinked YAML once under the real path when both match' do
      analysis = analyze_after(owners.merge('config/ok.yml' => other_file), config: yaml_config) { |root| root.join('config/l.yml').make_symlink('ok.yml') }

      expect(analysis.errors).to eq([])
      expect(analysis.references.select { |reference| reference.kind == :yaml }.map(&:path).uniq).to eq(['config/ok.yml'])
    end

    it 'reads a symlinked YAML under the link path when its target is not matched' do
      config = yaml_config(files: ['config/l.yml'])
      analysis = analyze_after(owners.merge('config/ok.yml' => other_file), config:) { |root| root.join('config/l.yml').make_symlink('ok.yml') }

      expect(analysis.references.select { |reference| reference.kind == :yaml }.map(&:path).uniq).to eq(['config/l.yml'])
    end

    it 'reads every pattern of an entry' do
      config = yaml_config(files: ['config/a.yml', 'config/b.yml'], keys: { job: job_patterns })
      files = owners.merge('config/a.yml' => "job: Billing::SyncJob\n", 'config/b.yml' => "job: Billing::SyncJob\n")

      expect(analyze_boundaries(files, config:).references.select { |reference| reference.kind == :yaml }.map(&:path)).to eq(%w[config/a.yml config/b.yml])
    end

    it 'reports a failure once when two entries match the same file' do
      config = <<~YAML
        #{boundaries_config.chomp}
          yaml_references:
            - files: ['config/*.yml']
              keys: { job: ['**/*.rb'] }
            - files: ['config/s.yml']
              keys: { job: ['**/*.rb'] }
      YAML
      files = owners.merge('config/s.yml' => "- job: 12\n- job: [unclosed\n")

      expect(boundary_errors(files, config:).size).to eq(1)
      expect(boundary_errors(owners.merge('config/s.yml' => "- job: 12\n"), config:)).to eq([not_a_path(1, '12')])
    end

    it 'reads a file matched by two entries once and judges it by the keys of both' do
      config = <<~YAML
        #{boundaries_config.chomp}
          yaml_references:
            - files: ['config/*.yml']
              keys: { job: ['packs/*/public/jobs/**/*.rb'] }
            - files: ['config/s.yml']
              keys: { job: ['packs/*/public/jobs/**/*.rb'], worker: ['packs/*/public/workers/**/*.rb'] }
      YAML
      files = owners.merge('config/s.yml' => "- job: Billing::SyncJob\n- worker: Billing::PurgeWorker\n", 'config/w.yml' => other_file)

      references = analyze_boundaries(files, config:).references.select { |reference| reference.path == 'config/s.yml' }

      expect(references.map { |reference| [reference.line, reference.key] }).to eq([[1, 'job'], [2, 'worker']])
    end
  end

  describe 'slots' do
    it 'reads a name under a configured key' do
      expect(yaml_references_of('- job: Billing::SyncJob')).to eq(['1 Billing::SyncJob -> packs/b'])
    end

    it 'removes a leading :: from a plain or quoted name' do
      expect(yaml_references_of("- job: \"::Billing::SyncJob\"\n- job: ::Billing::SyncJob\n")).to eq(['1 Billing::SyncJob -> packs/b', '2 Billing::SyncJob -> packs/b'])
    end

    it 'reads a symbol-style key' do
      expect(yaml_violations('- :job: Billing::Typo')).to eq(['config/s.yml:1: Billing::Typo is not owned by any scanned file (named under job)'])
    end

    it 'reads a quoted key and a quoted value' do
      expect(yaml_references_of(%(- "job": 'Billing::SyncJob'))).to eq(['1 Billing::SyncJob -> packs/b'])
    end

    it 'ignores a key that is not configured' do
      expect(yaml_violations('- jobb: Gone')).to eq([])
    end

    it 'does not read a configured key written as a value' do
      expect(yaml_violations('- name: job')).to eq([])
    end

    it 'reads every item of a sequence value, each at its own line' do
      expect(yaml_violations("- job: [Billing::SyncJob, Gone]\n")).to eq(['config/s.yml:1: Gone is not owned by any scanned file (named under job)'])
      expect(yaml_violations("- job:\n    - Billing::SyncJob\n    - Gone\n")).to eq(['config/s.yml:3: Gone is not owned by any scanned file (named under job)'])
    end

    it 'reads mappings at any depth and in every document' do
      yaml = "schedule:\n  nightly:\n    job: Billing::SyncJob\n---\nlist:\n  - name: x\n    job: Gone\n"

      expect(yaml_violations(yaml)).to eq(['config/s.yml:7: Gone is not owned by any scanned file (named under job)'])
      expect(yaml_references_of(yaml)).to eq(['3 Billing::SyncJob -> packs/b'])
    end

    it 'visits a mapping nested inside a sequence value of a configured key' do
      errors = ['config/s.yml:2: job: a mapping is not a constant path', not_a_path(2, '5', key: 'worker')]

      expect(yaml_errors("job:\n  - {worker: 5}\n")).to eq(errors)
    end

    it 'matches keys exactly and case-sensitively' do
      expect(yaml_violations("Job: Gone\njobs: Gone\njob_name: Gone\nmy_job: Gone\njob: Billing::SyncJob\n")).to eq([])
    end

    it 'ignores a complex key' do
      expect(yaml_errors("- ? [job]\n  : Gone\n")).to eq([])
      expect(yaml_violations("- ? [job]\n  : Gone\n")).to eq([])
    end

    it 'ignores a tag on the value' do
      expect(yaml_references_of('- job: !!str Billing::SyncJob')).to eq(['1 Billing::SyncJob -> packs/b'])
    end

    it 'reads an anchored mapping once, at the anchor, and never at a merge site' do
      yaml = "base: &d {job: Billing::SyncJob}\nlist:\n  - <<: *d\n  - <<: *d\n"

      expect(yaml_references_of(yaml)).to eq(['1 Billing::SyncJob -> packs/b'])
    end

    it 'reads an empty list as naming nothing' do
      expect(yaml_errors('- job: []')).to eq([])
      expect(yaml_references_of('- job: []')).to eq([])
    end

    it 'reports the line of a name deep in the file' do
      yaml = "#{"# filler\n" * 40}a:\n  b:\n    c:\n      job: Gone\n"

      expect(yaml_violations(yaml)).to eq(['config/s.yml:44: Gone is not owned by any scanned file (named under job)'])
    end

    it 'yields nothing for an empty file or document' do
      expect(yaml_errors('')).to eq([])
      expect(yaml_errors("---\n")).to eq([])
      expect(yaml_errors("# nothing\n")).to eq([])
    end
  end

  describe 'names' do
    it 'is clean for a name in the key layer' do
      expect(yaml_violations('- job: Billing::SyncJob')).to eq([])
    end

    it 'reports a typo as not owned' do
      expect(yaml_violations('- job: Billing::SyncJobb')).to eq(['config/s.yml:1: Billing::SyncJobb is not owned by any scanned file (named under job)'])
    end

    it 'exits 1 with the unknown name on a typo' do
      status, stdout, stderr = run_boundaries(owners.merge('config/s.yml' => '- job: Billing::SyncJobb', 'config/w.yml' => other_file), config: yaml_config)

      expect(status).to eq(1)
      expect(stdout).to be_empty
      expect(stderr).to eq("lint-boundaries: 1 violation(s):\n  config/s.yml:1: Billing::SyncJobb is not owned by any scanned file (named under job)\n")
    end

    it 'does not trim a name to the owned constant it starts with' do
      analysis = analyze_yaml('- job: Billing::SyncJob::Typo')

      expect(analysis.violations.map(&:message)).to eq(['config/s.yml:1: Billing::SyncJob::Typo is not owned by any scanned file (named under job)'])
      expect(analysis.references.map(&:constant)).not_to include('Billing::SyncJob::Typo')
    end

    it 'reports a bare namespace as not owned' do
      expect(yaml_violations('- job: Billing')).to eq(['config/s.yml:1: Billing is not owned by any scanned file (named under job)'])
    end

    it 'reports an unknown constant as not owned' do
      expect(yaml_violations('- job: Gone::Class')).to eq(['config/s.yml:1: Gone::Class is not owned by any scanned file (named under job)'])
    end

    it 'reports a name defined outside the key patterns' do
      message = 'config/s.yml:1: Widget is defined in packs/b/public/models/widget.rb, outside what job may name (packs/*/{public/,}jobs/**/*.rb)'

      expect(yaml_violations('- job: Widget')).to eq([message])
    end

    it 'reports a name of another key as wrong owner naming the worker patterns' do
      message = 'config/s.yml:1: Billing::SyncJob is defined in packs/b/public/jobs/billing/sync_job.rb, outside what worker may name (packs/*/public/workers/**/*.rb)'

      expect(yaml_violations('- worker: Billing::SyncJob')).to eq([message])
    end

    it 'judges a private name in the key layer by the normal rules only' do
      files = owners.except('packs/b/models/secret.rb').merge('packs/b/jobs/secret.rb' => "class Secret\nend\n")

      expect(yaml_violations('- job: Secret', files:)).to eq(['config/s.yml:1: Secret is private to packs/b (packs/b/jobs/secret.rb)'])
    end

    it 'prints the wrong owner and the normal violation for one reference' do
      messages = ['config/s.yml:1: Secret is defined in packs/b/models/secret.rb, outside what job may name (packs/*/{public/,}jobs/**/*.rb)',
                  'config/s.yml:1: Secret is private to packs/b (packs/b/models/secret.rb)']

      expect(yaml_violations('- job: Secret')).to eq(messages)
    end

    it 'judges a name of an invisible package by the normal rules' do
      files = owners.merge('packs/a/package.yml' => manifest, 'packs/b/package.yml' => manifest(visible_to: []))
      config = yaml_config(files: ['{config,packs/*/config}/*.yml'])

      messages = [
        'packs/a/config/s.yml:1: Billing::SyncJob belongs to packs/b, which is not visible to packs/a',
        'packs/a/config/s.yml:1: Billing::SyncJob belongs to packs/b, which packs/a does not depend on'
      ]

      expect(yaml_violations('- job: Billing::SyncJob', path: 'packs/a/config/s.yml', files:, config:)).to eq(messages)
    end

    it 'allows a package to name its own constant' do
      config = yaml_config(files: ['{config,packs/*/config}/*.yml'])

      expect(yaml_violations('- job: Billing::SyncJob', path: 'packs/b/config/s.yml', config:)).to eq([])
    end

    it 'reports a bare class in a file named otherwise as not owned' do
      files = owners.merge('packs/b/public/jobs/many.rb' => "class OneJob\nend\n\nclass TwoJob\nend\n")

      expect(yaml_violations('- job: OneJob', files:)).to eq(['config/s.yml:1: OneJob is not owned by any scanned file (named under job)'])
    end

    it 'reports a name defined in an excluded file as not owned' do
      config = yaml_config(exclude: ['packs/b/public/jobs/billing/**'])

      expect(yaml_violations('- job: Billing::SyncJob', config:)).to eq(['config/s.yml:1: Billing::SyncJob is not owned by any scanned file (named under job)'])
    end

    it 'prints no violation next to an error of the sources' do
      config = yaml_config(sources: 'nowhere/**/*.rb')
      analysis = analyze_yaml('- job: Gone', config:)

      expect(analysis.errors).to eq(['boundaries.sources nowhere/**/*.rb matches no file (fix or remove the pattern)'])
      expect(analysis.violations).to be_empty
      expect(analysis.references).to be_empty
    end

    it 'checks a name against the patterns of each entry that reads the file' do
      config = <<~YAML
        #{boundaries_config.chomp}
          yaml_references:
            - files: ['config/*.yml']
              keys: { job: ['packs/*/public/jobs/**/*.rb'], worker: ['packs/*/public/workers/**/*.rb'] }
            - files: ['config/s.yml']
              keys: { job: ['packs/*/public/models/**/*.rb'] }
      YAML
      message = 'config/s.yml:1: Billing::SyncJob is defined in packs/b/public/jobs/billing/sync_job.rb, outside what job may name (packs/*/public/models/**/*.rb)'

      expect(yaml_violations('- job: Billing::SyncJob', config:)).to eq([message])
    end

    it 'reports a gem or standard library constant as not owned' do
      expect(yaml_violations('- job: ActiveStorage::PurgeJob')).to eq(['config/s.yml:1: ActiveStorage::PurgeJob is not owned by any scanned file (named under job)'])
    end

    it 'never lets a YAML file own a constant' do
      files = owners.merge('packs/a/config/widget.yml' => "job: Widget\n")

      expect(analyze_boundaries(files, config: yaml_config(files: ['packs/a/config/*.yml'])).files).not_to include('packs/a/config/widget.yml')
    end

    it 'judges a host YAML naming a constant of a package not visible to the host' do
      files = owners.merge('packs/b/package.yml' => manifest(visible_to: ['packs/a']))

      expect(yaml_violations('- job: Billing::SyncJob', files:)).to eq(['config/s.yml:1: Billing::SyncJob belongs to packs/b, which is not visible to the host'])
    end

    it 'judges a package YAML naming an undeclared package' do
      files = owners.merge('packs/a/package.yml' => manifest)
      config = yaml_config(files: ['{config,packs/*/config}/*.yml'])

      expect(yaml_violations('- job: Billing::SyncJob', path: 'packs/a/config/s.yml', files:,
                                                        config:
      )
            ).to eq(['packs/a/config/s.yml:1: Billing::SyncJob belongs to packs/b, which packs/a does not depend on'])
    end

    it 'judges a package YAML naming a host constant' do
      config = yaml_config(files: ['{config,packs/*/config}/*.yml'], keys: { job: ['**/*.rb'] })
      files = owners.merge('config/w.yml' => "job: HostBase\n")

      message = 'packs/a/config/s.yml:1: HostBase belongs to the host, which packages cannot reference'

      expect(yaml_violations('- job: HostBase', path: 'packs/a/config/s.yml', files:, config:, other: "job: HostBase\n")).to eq([message])
    end

    it 'judges a YAML under a nested package directory as the nested package' do
      files = owners.merge('packs/a/inner/package.yml' => manifest, 'packs/a/inner/models/inner_base.rb' => "class InnerBase\nend\n")
      config = yaml_config(files: ['{config,packs/**/config}/*.yml']).sub('packages: [packs/*]', 'packages: [packs/*, packs/a/inner]')

      message = 'packs/a/inner/config/s.yml:1: Billing::SyncJob belongs to packs/b, which packs/a/inner does not depend on'

      expect(yaml_violations('- job: Billing::SyncJob', path: 'packs/a/inner/config/s.yml', files:, config:)).to eq([message])
      expect(yaml_violations('- job: Billing::SyncJob', path: 'packs/a/config/s.yml', files:, config:)).to eq([])
    end
  end

  describe 'malformed values' do
    it 'reports a number' do
      expect(yaml_errors('- job: 12')).to eq([not_a_path(1, '12')])
    end

    it 'reports a null value' do
      expect(yaml_errors('- job:')).to eq([not_a_path(1, '')])
    end

    it 'reports ~ and null' do
      expect(yaml_errors("- job: ~\n- job: null\n")).to eq([not_a_path(1, '~'), not_a_path(2, 'null')])
    end

    it 'reports a boolean' do
      expect(yaml_errors('- job: true')).to eq([not_a_path(1, 'true')])
    end

    it 'reports other text' do
      expect(yaml_errors('- job: some text')).to eq([not_a_path(1, 'some text')])
    end

    it 'reports a lower-case name and a trailing separator' do
      expect(yaml_errors("- job: sync_job\n- job: \"Billing::\"\n")).to eq([not_a_path(1, 'sync_job'), not_a_path(2, 'Billing::')])
    end

    it 'does not tolerate padding' do
      expect(yaml_errors('- job: " Billing::SyncJob"')).to eq([not_a_path(1, ' Billing::SyncJob')])
    end

    it 'reports a block scalar with its trailing newline' do
      expect(yaml_errors("- job: |\n    Billing::SyncJob\n")).to eq([not_a_path(1, "Billing::SyncJob\n")])
    end

    it 'reports a block scalar whatever its chomping indicator' do
      expect(yaml_errors("- job: |-\n    Billing::SyncJob\n")).to eq([not_a_path(1, 'Billing::SyncJob')])
      expect(yaml_errors("- job: >-\n    Billing::SyncJob\n")).to eq([not_a_path(1, 'Billing::SyncJob')])
      expect(yaml_errors("- job: >\n    Billing::SyncJob\n")).to eq([not_a_path(1, "Billing::SyncJob\n")])
    end

    it 'lists the errors of one file by line, nested ones before a later root-level one' do
      yaml = "x:\n  job: 12\njob: 13\n"

      expect(yaml_errors(yaml)).to eq([not_a_path(2, '12'), not_a_path(3, '13')])
    end

    it 'lists an alias key after the bad value above it' do
      yaml = "k0: &k job\nx:\n  job: 12\n*k : 1\n"

      expect(yaml_errors(yaml)).to eq([not_a_path(3, '12'), 'config/s.yml:4: an alias used as a mapping key could hide a configured key (write the key out)'])
    end

    it 'keeps the order found for errors on one line' do
      expect(yaml_errors('- job: [1, 2]')).to eq([not_a_path(1, '1'), not_a_path(1, '2')])
    end

    it 'reports a mapping' do
      expect(yaml_errors('- job: {a: B}')).to eq(['config/s.yml:1: job: a mapping is not a constant path'])
    end

    it 'reports an alias value at the alias line' do
      expect(yaml_errors("- x: &x Billing::SyncJob\n- job: *x\n")).to eq(['config/s.yml:2: job: an alias is not followed (write the constant path here)'])
    end

    it 'reports an alias item and not the item before it' do
      yaml = "- x: &x Billing::SyncJob\n- job:\n    - Billing::SyncJob\n    - *x\n"

      expect(yaml_errors(yaml)).to eq(['config/s.yml:4: job: an alias is not followed (write the constant path here)'])
    end

    it 'reports a nested list' do
      expect(yaml_errors('- job: [[Billing::SyncJob]]')).to eq(['config/s.yml:1: job: a nested list is not a constant path'])
    end

    it 'reports a mapping item of a list' do
      expect(yaml_errors('- job: [{a: B}]')).to eq(['config/s.yml:1: job: a mapping is not a constant path'])
    end

    it 'reports an alias used as a key' do
      expect(yaml_errors("- k: &k job\n- *k : Billing::SyncJob\n")).to eq(['config/s.yml:2: an alias used as a mapping key could hide a configured key (write the key out)'])
    end

    it 'reports an alias key whatever its anchor' do
      expect(yaml_errors("- k: &k other\n- *k : x\n")).to eq(['config/s.yml:2: an alias used as a mapping key could hide a configured key (write the key out)'])
    end

    it 'reports the error of a value inside a document after the first' do
      expect(yaml_errors("- job: Billing::SyncJob\n---\n- job: 7\n")).to eq([not_a_path(3, '7')])
    end

    it 'reports a value of an option key matched by a broad pattern' do
      expect(yaml_errors('- options: {job: false}')).to eq([not_a_path(1, 'false')])
    end

    it 'reports an ERB tag as not a constant path' do
      expect(yaml_errors('- job: <%= x %>')).to eq([not_a_path(1, '<%= x %>')])
    end

    it 'lists the errors of a file in line order' do
      expect(yaml_errors("- job: 3\n- job: [a]\n- job: 1\n")).to eq([not_a_path(1, '3'), not_a_path(2, 'a'), not_a_path(3, '1')])
    end

    it 'prints only the errors when violations exist too' do
      analysis = analyze_yaml("- job: [Billing::SyncJob, 5]\n- job: Gone\n")

      expect(analysis.errors).to eq([not_a_path(1, '5')])
      expect(analysis.violations).to be_empty
      expect(analysis.references).to be_empty
    end
  end

  describe 'parsing' do
    it 'reports a syntax error with the file and line and stops judging' do
      analysis = analyze_yaml("job: Billing::SyncJob\nbad: [1\n")

      expect(analysis.errors.size).to eq(1)
      expect(analysis.errors.first).to match(%r{\Aconfig/s\.yml:2: syntax error: })
      expect(analysis.references).to be_empty
      expect(analysis.violations).to be_empty
    end

    it 'adds the ERB hint to a syntax error in a file that holds an ERB tag' do
      errors = yaml_errors("a: [<%= x %>\n")

      expect(errors.size).to eq(1)
      expect(errors.first).to end_with(' (ERB is not evaluated; add the file to boundaries.exclude if it is a template)')
    end

    it 'adds no hint to a syntax error in a file without an ERB tag' do
      expect(yaml_errors("a: [1\n").first).not_to include('ERB')
    end

    it 'reports an invalid UTF-8 file as an error without references' do
      analysis = analyze_yaml("job: Billing::SyncJob\n\xFF".b)

      expect(analysis.errors).to eq(['config/s.yml: invalid UTF-8'])
      expect(analysis.references).to be_empty
    end

    it 'reports an unreadable file as an error without references' do
      skip 'root ignores file modes' if Process.uid.zero?
      analysis = analyze_after(owners.merge('config/j.yml' => other_file), config: yaml_config) { |root| root.join('config/j.yml').chmod(0) }

      expect(analysis.errors).to match([%r{\Aconfig/j\.yml: cannot read}])
      expect(analysis.references).to be_empty
    end

    it 'reports no unused key when a file has a syntax error' do
      errors = yaml_errors("job: [unclosed\n", other: "- job: Billing::SyncJob\n")

      expect(errors.size).to eq(1)
      expect(errors.first).to match(%r{\Aconfig/s\.yml:1: syntax error})
    end
  end

  describe 'owner patterns of one key' do
    it 'accepts a name whose owner matches only one of several patterns' do
      keys = { job: ['packs/*/public/jobs/**/*.rb', 'packs/*/jobs/**/*.rb'], worker: worker_patterns }

      expect(yaml_violations('- job: Billing::SyncJob', config: yaml_config(keys:))).to eq([])
    end

    it 'names every pattern of the key when the owner matches none' do
      keys = { job: ['packs/*/jobs/**/*.rb', 'packs/*/tasks/**/*.rb'], worker: worker_patterns }
      lines = yaml_violations('- job: Billing::SyncJob', config: yaml_config(keys:))

      expect(lines.size).to eq(1)
      expect(lines.first).to include('outside what job may name (packs/*/jobs/**/*.rb, packs/*/tasks/**/*.rb)')
    end
  end

  describe 'order of the references' do
    it 'lists the references of one name in the order of their entries' do
      files = owners.except('packs/b/models/secret.rb').merge('packs/b/jobs/secret.rb' => "class Secret\nend\n")
      patterns = (1..12).map { |number| number == 6 ? 'packs/*/jobs/**/*.rb' : "packs/*/layer#{number}/**/*.rb" }
      entries = patterns.map { |pattern| "    - files: ['config/s.yml']\n      keys: { job: [#{pattern.inspect}] }\n" }.join
      config = "#{boundaries_config}  yaml_references:\n#{entries}"

      expect(yaml_violations('- job: Secret', files:, config:)).to eq(
        [
          'config/s.yml:1: Secret is defined in packs/b/jobs/secret.rb, outside what job may name (packs/*/layer1/**/*.rb)',
          'config/s.yml:1: Secret is private to packs/b (packs/b/jobs/secret.rb)'
        ]
      )
    end
  end

  describe 'unused keys' do
    it 'reports a configured key that appears nowhere' do
      expect(yaml_errors('- job: Billing::SyncJob',
                         other: "- job: Billing::SyncJob\n"
                        )
            ).to eq(['boundaries.yaml_references key worker never appears in config/*.yml (fix the key or remove it)'])
    end

    it 'counts a slot with a bad value as an appearance' do
      expect(yaml_errors('- worker: 5', other: "- job: Billing::SyncJob\n")).to eq([not_a_path(1, '5', key: 'worker')])
    end

    it 'still reports a missing key when another slot has a bad value' do
      errors = yaml_errors('- job: 12', other: "- job: Billing::SyncJob\n", config: yaml_config(files: ['config/s.yml']))

      expect(errors).to eq([not_a_path(1, '12'), 'boundaries.yaml_references key worker never appears in config/s.yml (fix the key or remove it)'])
    end

    it 'still reports a missing key when a file has an alias key' do
      errors = yaml_errors("- k: &k job\n- *k : x\n- job: Billing::SyncJob\n", config: yaml_config(files: ['config/s.yml']))

      expect(errors).to eq(
        [
          'config/s.yml:2: an alias used as a mapping key could hide a configured key (write the key out)',
          'boundaries.yaml_references key worker never appears in config/s.yml (fix the key or remove it)'
        ]
      )
    end

    it 'counts a symbol-style slot as an appearance' do
      expect(yaml_errors('- :worker: Billing::PurgeWorker', other: "- job: Billing::SyncJob\n")).to eq([])
    end

    it 'joins the patterns of the entry' do
      config = yaml_config(files: ['config/s.yml', 'config/w.yml'], keys: { job: job_patterns, extra: ['**/*.rb'] })

      expect(yaml_errors('- job: Billing::SyncJob', config:)).to eq(['boundaries.yaml_references key extra never appears in config/s.yml, config/w.yml (fix the key or remove it)'])
    end

    it 'does not report a key when the entry matches no file' do
      errors = boundary_errors(base_files, config: yaml_config)

      expect(errors).to eq(['boundaries.yaml_references config/*.yml matches no file (fix or remove the pattern)'])
    end

    it 'does not report a key when a file of the entry cannot be read' do
      analysis = analyze_after(owners.merge('config/j.yml' => "- job: Billing::SyncJob\n"), config: yaml_config) do |root|
        root.join('config/out.yml').make_symlink('/nonexistent')
      end

      expect(analysis.errors).to eq(['config/out.yml: is not a readable file'])
    end

    it 'judges the keys of each entry on its own' do
      config = <<~YAML
        #{boundaries_config.chomp}
          yaml_references:
            - files: ['config/s.yml']
              keys: { job: ['**/*.rb'] }
            - files: ['config/w.yml']
              keys: { job: ['**/*.rb'], extra: ['**/*.rb'] }
      YAML

      expect(yaml_errors('- job: Billing::SyncJob', config:)).to eq(['boundaries.yaml_references key extra never appears in config/w.yml (fix the key or remove it)'])
    end
  end

  describe 'exclude' do
    it 'does not read a YAML file that exclude matches' do
      config = yaml_config(exclude: ['config/s.yml'])

      expect(yaml_errors('- job: 12', config:)).to eq([])
      expect(yaml_violations('- job: Gone', config:)).to eq([])
    end

    it 'still reports a pattern that matches no file before exclusion' do
      config = yaml_config(files: ['config/*.yml', 'nowhere/*.yml'], exclude: ['config/s.yml'])

      expect(yaml_errors('- job: 12', config:)).to eq(['boundaries.yaml_references nowhere/*.yml matches no file (fix or remove the pattern)'])
    end

    it 'does not read a file that exclude matches even when it is the only match of a pattern' do
      config = yaml_config(exclude: ['config/*.yml'])

      expect(yaml_errors('- job: 12', config:).grep(/not a constant path/)).to eq([])
    end

    it 'reports every key of an entry whose files are all excluded' do
      config = yaml_config(exclude: ['config/*.yml'])

      expect(yaml_errors('- job: 12', config:)).to eq(
        [
          'boundaries.yaml_references key job never appears in config/*.yml (fix the key or remove it)',
          'boundaries.yaml_references key worker never appears in config/*.yml (fix the key or remove it)'
        ]
      )
    end

    it 'counts only the files that are read for unused keys' do
      config = yaml_config(keys: { job: job_patterns, worker: worker_patterns }, exclude: ['config/w.yml'])

      expect(yaml_errors('- job: Billing::SyncJob', config:)).to eq(['boundaries.yaml_references key worker never appears in config/*.yml (fix the key or remove it)'])
    end

    it 'applies a syntax error hint only to files that are read' do
      config = yaml_config(exclude: ['config/s.yml'])

      expect(yaml_errors("a: [<%= x %>\n", config:)).to eq([])
    end
  end

  describe 'analysis' do
    it 'lists a resolved name as a :yaml reference carrying its key and allowed patterns' do
      reference = analyze_yaml('- job: Billing::SyncJob').references.find { |found| found.path == 'config/s.yml' }

      expect(reference).to have_attributes(kind: :yaml, line: 1, constant: 'Billing::SyncJob', from: '.', to: 'packs/b', key: 'job', allowed: job_patterns, public?: true)
    end

    it 'leaves key and allowed nil on references of other kinds' do
      analysis = analyze_boundaries(owners.merge('packs/a/models/mine.rb' => "class Mine\n  Widget\nend\n"))
      reference = analysis.references.find { |found| found.constant == 'Widget' }

      expect(reference).to have_attributes(key: nil, allowed: nil)
    end

    it 'keeps an unknown name out of the references' do
      analysis = analyze_yaml('- job: Gone')

      expect(analysis.violations.map(&:message)).to eq(['config/s.yml:1: Gone is not owned by any scanned file (named under job)'])
      expect(analysis.references.map(&:constant)).not_to include('Gone')
      expect(analysis.cross_package_references.map(&:constant)).not_to include('Gone')
    end

    it 'gives a violation its reason and key' do
      violation = analyze_yaml('- job: Widget').violations.find { |found| found.path == 'config/s.yml' }

      expect(violation).to have_attributes(reason: :wrong_owner, key: 'job', owner_path: 'packs/b/public/models/widget.rb')
    end

    it 'reports a reference once when two entries name it with the same patterns' do
      config = <<~YAML
        #{boundaries_config.chomp}
          yaml_references:
            - files: ['config/*.yml']
              keys: { job: ['**/*.rb'] }
            - files: ['config/s.yml']
              keys: { job: ['**/*.rb'] }
      YAML

      expect(yaml_references_of('- job: Billing::SyncJob', config:, other: "- job: Billing::SyncJob\n")).to eq(['1 Billing::SyncJob -> packs/b'])
    end

    it 'sorts the references of Ruby and YAML files together by path and line' do
      files = owners.merge(
        'app/models/early.rb' => "class Early\n  Widget\nend\n",
        'packs/a/models/late.rb' => "class Late\n  Widget\nend\n"
      )
      references = analyze_yaml("- job: Billing::SyncJob\n- job: Billing::SyncJob\n", files:).references.reject { |reference| reference.path.start_with?('packs/b') }

      expect(references.map { |reference| [reference.path, reference.line] }).to eq(
        [['app/models/early.rb', 2], ['config/s.yml', 1], ['config/s.yml', 2], ['config/w.yml', 2], ['config/w.yml', 1], ['packs/a/models/late.rb', 2]].sort
      )
    end

    it 'counts the reference on a clean run' do
      status, stdout, stderr = run_boundaries(owners.merge('packs/a/config/jobs.yml' => '- job: Billing::SyncJob'),
                                              config: yaml_config(files: ['packs/a/config/*.yml'], keys: { job: job_patterns })
                                             )

      expect(status).to eq(0)
      expect(stdout).to eq("lint-boundaries: 1 cross-package references respect the boundaries of 2 packages\n")
      expect(stderr).to be_empty
    end
  end
end
