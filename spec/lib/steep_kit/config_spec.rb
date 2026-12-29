RSpec.describe SteepKit::Config do
  let(:root) { Pathname(Dir.mktmpdir) }

  after { FileUtils.remove_entry(root) if root.exist? }

  describe '.new' do
    it 'derives donor_paths as the signature paths not covered by checked_paths and freezes' do
      config = described_class.new(
        root:,
        signature_paths: ['app/models', 'app/actions', 'lib/clients'],
        checked_paths: ['app/actions', 'lib/clients']
      )

      expect(config.donor_paths).to eq(['app/models'])
      expect(config).to be_frozen
    end

    it 'defaults checked_paths to signature_paths when omitted' do
      config = described_class.new(root:, signature_paths: ['lib'])

      expect(config.checked_paths).to eq(['lib'])
      expect(config.donor_paths).to eq([])
    end

    it 'treats coverage as path-segment containment, not string prefixes' do
      config = described_class.new(root:, signature_paths: ['app'], checked_paths: ['app/actions'])
      expect(config.donor_paths).to eq(['app'])

      expect { described_class.new(root:, signature_paths: ['app'], checked_paths: ['apple']) }
        .to raise_error(SteepKit::Error, /checked_paths.*apple/)
    end

    it 'rejects checked paths outside signature scope' do
      expect do
        described_class.new(root:, signature_paths: ['app/actions'], checked_paths: ['lib/clients'])
      end.to raise_error(SteepKit::Error, %r{checked_paths.*lib/clients})
    end

    it 'uses empty conventions, default settings, and opt-in attr_json off by default' do
      config = described_class.new(root:, signature_paths: ['app'])

      expect(config.projected_root).to eq('sig/projected')
      expect(config.projections).to have_attributes(data_structs: true, aliases: true, attr_json: false)
      expect(config.checks).to have_attributes(rbs_collection: true, lint_inline: true, lint_constant_access: true, lint_boundaries: true, projected_freshness: true)
      expect(config.steep).to have_attributes(
        literal_constants: true, value_classes: true, alias_skip: true,
        signature_only_donors: true, index_signatures: true, compact_completed_typing: true, fast_group: nil
      )
      expect(config.rbs_rails).to have_attributes(
        postgres_arrays: true, custom_type_rbs_type: true, pure_nilable_readers: true, scratch_suffix: '_rbs_scratch'
      )
      expect(config.conventions).to be_empty_mixins
      expect(config.conventions.superclasses).to eq({})
    end

    context 'with custom settings and formalized mixin conventions' do
      let(:config) do
        described_class.new(
          root:,
          signature_paths: ['app'],
          projected_root: 'rbs/projected',
          projections: { attr_json: true, aliases: false },
          checks: { lint_constant_access: false },
          steep: { fast_group: 'app', compact_completed_typing: false },
          rbs_rails: { pure_nilable_readers: false, scratch_suffix: '_tmp' },
          mixins: {
            class_methods: ['Lockable', { include: 'Concern', extend: 'Concern::DSL' }],
            aliases: [{ for: 'Actions::Base', alias: 'call!', to: 'call', require_typed: true }],
            nested_classes: [
              { for: 'Actions::Async', name: 'Worker', include: ['Job'], extend: ['Job::ClassMethods'] },
              { for: 'Engine::Async', name: 'Worker', superclass: 'Engine::Job' }
            ]
          },
          superclasses: { '::Engine.record_base': 'ApplicationRecord' }
        )
      end

      it 'parses custom paths and feature toggles' do
        expect(config.projected_root).to eq('rbs/projected')
        expect(config.projections).to have_attributes(attr_json: true, aliases: false, data_structs: true)
        expect(config.checks).to have_attributes(lint_constant_access: false, lint_inline: true)
        expect(config.steep).to have_attributes(fast_group: 'app', compact_completed_typing: false)
        expect(config.rbs_rails).to have_attributes(pure_nilable_readers: false, scratch_suffix: '_tmp')
      end

      it 'normalizes mixin rules and dynamic superclasses to absolute names' do
        expect(config.conventions.class_methods).to eq(
          [
            SteepKit::Conventions::ClassMethodRule.new(mixin: '::Lockable', extension: '::Lockable::ClassMethods'),
            SteepKit::Conventions::ClassMethodRule.new(mixin: '::Concern', extension: '::Concern::DSL')
          ]
        )
        expect(config.conventions.aliases).to eq(
          [SteepKit::Conventions::AliasRule.new(on: '::Actions::Base', alias_name: :call!, target_name: :call, require_typed: true)]
        )
        expect(config.conventions.nested_classes).to eq(
          [
            SteepKit::Conventions::NestedClassRule.new(on: '::Actions::Async', name: :Worker, superclass: nil, includes: ['::Job'], extends: ['::Job::ClassMethods']),
            SteepKit::Conventions::NestedClassRule.new(on: '::Engine::Async', name: :Worker, superclass: '::Engine::Job', includes: [], extends: [])
          ]
        )
        expect(config.conventions.superclass_for('Engine.record_base')).to eq('::ApplicationRecord')
      end
    end

    it 'rejects malformed mixin conventions' do
      build = ->(**options) { described_class.new(root:, signature_paths: ['app'], **options) }

      expect { build.call(mixins: ['Lockable']) }.to raise_error(SteepKit::Error, /mixins must be a mapping/)
      expect { build.call(mixins: { bogus: [] }) }.to raise_error(SteepKit::Error, /mixins has unknown keys: bogus/)
      expect { build.call(mixins: { class_methods: [42] }) }.to raise_error(SteepKit::Error, /strings or mappings/)
      expect { build.call(mixins: { aliases: [{ for: 'Actions::Base' }] }) }.to raise_error(SteepKit::Error, /missing: alias, to/)
      expect { build.call(mixins: { aliases: [{ for: 'Actions::Base', on: 'Actions::Base', alias: 'call!', to: 'call' }] }) }
        .to raise_error(SteepKit::Error, /cannot set both for and on/)
      expect { build.call(mixins: { aliases: [{ for: 'Actions::Base', alias: 'BadName', to: 'call' }] }) }.to raise_error(SteepKit::Error, /method name/)
      expect { build.call(mixins: { nested_classes: [{ for: 'Async', name: 'worker' }] }) }.to raise_error(SteepKit::Error, /constant name/)
    end

    it 'rejects malformed superclasses and section settings' do
      build = ->(**options) { described_class.new(root:, signature_paths: ['app'], **options) }

      expect { build.call(superclasses: ['Engine.record_base']) }.to raise_error(SteepKit::Error, /superclasses must be a mapping/)
      expect { build.call(projections: { attr_json: 'yes' }) }.to raise_error(SteepKit::Error, /must be a boolean/)
      expect { build.call(rbs_rails: { scratch_suffix: '' }) }.to raise_error(SteepKit::Error, /non-empty string/)
    end

    it 'leaves boundaries off unless the section is present' do
      expect(described_class.new(root:, signature_paths: ['app']).boundaries).to be_nil
    end

    it 'parses the boundaries section with defaults' do
      config = described_class.new(root:, signature_paths: ['app'], boundaries: { packages: ['packs/*'], sources: ['app/**/*.rb'] })

      expect(config.boundaries).to have_attributes(
        packages: ['packs/*'], sources: ['app/**/*.rb'], exclude: [], host: %w[app lib], ruby_extensions: [], public_path: 'public', inflections: nil
      )
      expect(config.boundaries).to be_frozen
    end

    it 'tells a configured host from the default one' do
      build = ->(extra) { described_class.new(root:, signature_paths: ['app'], boundaries: { packages: ['packs/*'], sources: ['app/**/*.rb'] }.merge(extra)).boundaries }

      expect(build.call({}).host_configured?).to be(false)
      expect(build.call(host: [])).to have_attributes(host: [], host_configured?: true)
      expect(build.call(host: %w[app lib])).to have_attributes(host: %w[app lib], host_configured?: true)
      expect(build.call({}).with(host: ['lib'])).to have_attributes(host: ['lib'], host_configured?: true)
      expect(build.call(host: %w[app lib]).with(host: SteepKit::Settings::DEFAULT_BOUNDARIES_HOST, host_configured: false)).to eq(build.call({}))
      expect(build.call({})).not_to eq(build.call(host: %w[app lib]))
      expect(build.call({}).to_h).to include(host: %w[app lib], host_configured: false)
    end

    it 'parses explicit boundaries settings' do
      config = described_class.new(
        root:, signature_paths: ['app'],
        boundaries: { packages: ['engines/*'], sources: ['lib/**/*.rb'], exclude: ['lib/gen/**'], host: ['lib'], public_path: 'api', inflections: 'config/inflections.rb' }
      )

      expect(config.boundaries).to have_attributes(exclude: ['lib/gen/**'], host: ['lib'], public_path: 'api', inflections: 'config/inflections.rb')
    end

    it 'cleans leading ./ and trailing slashes from boundaries paths' do
      config = described_class.new(
        root:, signature_paths: ['app'], boundaries: { packages: ['./packs/*'], sources: ['./app/**/*.rb'], host: ['app/'], public_path: 'public/' }
      )

      expect(config.boundaries).to have_attributes(packages: ['packs/*'], sources: ['app/**/*.rb'], host: ['app'], public_path: 'public')
    end

    it 'rejects malformed boundaries sections' do
      build = ->(boundaries) { described_class.new(root:, signature_paths: ['app'], boundaries:) }
      valid = { packages: ['packs/*'], sources: ['app/**/*.rb'] }

      expect { build.call(['packs/*']) }.to raise_error(SteepKit::Error, /boundaries must be a mapping/)
      expect { build.call(valid.merge(bogus: 1)) }.to raise_error(SteepKit::Error, /boundaries has unknown keys: bogus/)
      expect { build.call(valid.except(:packages)) }.to raise_error(SteepKit::Error, /boundaries.packages is required/)
      expect { build.call(valid.except(:sources)) }.to raise_error(SteepKit::Error, /boundaries.sources is required/)
      expect { build.call(valid.merge(packages: 'packs')) }.to raise_error(SteepKit::Error, /boundaries.packages must be an array/)
      expect { build.call(valid.merge(packages: [])) }.to raise_error(SteepKit::Error, /boundaries.packages must not be empty/)
      expect { build.call(valid.merge(sources: [])) }.to raise_error(SteepKit::Error, /boundaries.sources must not be empty/)
    end

    it 'rejects malformed boundaries entries' do
      build = ->(boundaries) { described_class.new(root:, signature_paths: ['app'], boundaries:) }
      valid = { packages: ['packs/*'], sources: ['app/**/*.rb'] }

      expect { build.call(valid.merge(exclude: 'tmp')) }.to raise_error(SteepKit::Error, /boundaries.exclude must be an array/)
      expect { build.call(valid.merge(host: [''])) }.to raise_error(SteepKit::Error, /boundaries.host entries must be non-empty strings/)
      expect { build.call(valid.merge(packages: ['/abs'])) }.to raise_error(SteepKit::Error, /relative to the repository root/)
      expect { build.call(valid.merge(sources: ['../x/**'])) }.to raise_error(SteepKit::Error, /inside the repository root/)
      expect { build.call(valid.merge(packages: ['.'])) }.to raise_error(SteepKit::Error, /inside the repository root/)
      expect { build.call(valid.merge(host: ['./'])) }.to raise_error(SteepKit::Error, /inside the repository root/)
      expect { build.call(valid.merge(public_path: '.')) }.to raise_error(SteepKit::Error, /inside the repository root/)
      expect { build.call(valid.merge(public_path: 3)) }.to raise_error(SteepKit::Error, /boundaries.public_path entries must be non-empty strings/)
    end

    it 'rejects malformed path entries' do
      build = ->(signature_paths) { described_class.new(root:, signature_paths:, checked_paths: []) }

      expect { build.call('app') }.to raise_error(SteepKit::Error, /must be an array/)
      expect { build.call([nil]) }.to raise_error(SteepKit::Error, /must be strings/)
      expect { build.call(['']) }.to raise_error(SteepKit::Error, /cannot be empty/)
      expect { build.call(['/absolute']) }.to raise_error(SteepKit::Error, /must be relative/)
      expect { build.call(['../escape']) }.to raise_error(SteepKit::Error, /stay inside the repository root/)
    end

    it 'expands glob patterns in signature_paths and checked_paths while skipping empty dirs and applying exclude_paths' do
      %w[packs/a/operations/op.rb packs/a/public/models/m.rb packs/b/operations/b.rb packs/empty/operations/.keep].each do |rel|
        root.join(rel).tap { |file| file.dirname.mkpath }.write('')
      end

      config = described_class.new(
        root:,
        signature_paths: ['packs/*/{public/,}{models,operations}'],
        checked_paths: ['packs/*/{public/,}operations'],
        exclude_paths: ['packs/b/operations']
      )

      expect(config.signature_paths).to eq(%w[packs/a/operations packs/a/public/models])
      expect(config.checked_paths).to eq(%w[packs/a/operations])
      expect(config.donor_paths).to eq(%w[packs/a/public/models])
      expect(config.watch_roots).to eq([root.join('packs').to_s])
    end

    it 'resolves libraries, emit_path, and gem_signatures from loaded specs' do
      gem_dir = root.join('vendor_gem')
      gem_dir.join('sig').mkpath
      gem_dir.join('sig/demo-client.rbs').write("module Demo\nend\n")
      spec = Struct.new(:full_gem_path).new(gem_dir.to_s)

      config = described_class.new(
        root:, signature_paths: ['app'], libraries: %w[ipaddr socket],
        emit_path: 'sig/app.rbs', gem_signatures: ['demo-client', { gem: 'demo-client', path: 'sig/demo-client.rbs' }]
      )

      expect(config.libraries).to eq(%w[ipaddr socket])
      expect(config.emit_path).to eq('sig/app.rbs')
      expect(config.gem_signature_paths(specs: { 'demo-client' => spec })).to eq(['vendor_gem/sig/demo-client.rbs'])
    end

    it 'wires libraries, gem signatures, checked/excluded paths, and silent donors via #apply_to' do
      require 'steep'
      root.join('vendor_gem/sig').mkpath
      root.join('vendor_gem/sig/demo.rbs').write("module Demo\nend\n")
      specs = { 'demo' => Struct.new(:full_gem_path).new(root.join('vendor_gem').to_s) }
      config = described_class.new(root:, signature_paths: %w[app lib], checked_paths: ['app'], exclude_paths: ['app/legacy'], libraries: ['ipaddr'], gem_signatures: ['demo'])
      project = Steep::Project.new(steepfile_path: root.join('Steepfile'))
      Steep::Project::DSL.new(project:).target(:app) { config.apply_to(self, specs:) }

      expect(project.targets.first.options.libraries).to include('ipaddr')
      expect(project.targets.first.signature_pattern.patterns).to include('vendor_gem/sig/demo.rbs', 'sig/projected')
      expect([project.targets.first.inline_source_pattern.ignores, project.targets.first.groups.first.inline_source_pattern.ignores]).to eq([['app/legacy'], %w[app app/legacy]])
    end
  end

  describe '.load' do
    def write_manifest(content, relative: '.steep-kit.yml')
      target = root.join(relative)
      FileUtils.mkdir_p(target.dirname)
      target.write(content)
    end

    it 'discovers .steep-kit.yml, config/steep_kit.yml, and config/steep-kit.yml in order' do
      write_manifest("signature_paths: [lib]\n", relative: 'config/steep-kit.yml')
      expect(described_class.load(root:).config_path).to eq('config/steep-kit.yml')

      write_manifest("signature_paths: [app]\n", relative: 'config/steep_kit.yml')
      expect(described_class.load(root:).config_path).to eq('config/steep_kit.yml')

      write_manifest("signature_paths: [src]\n", relative: '.steep-kit.yml')
      expect(described_class.load(root:).config_path).to eq('.steep-kit.yml')
    end

    it 'installs the loaded config and conventions for the process' do
      write_manifest(<<~YAML)
        signature_paths: [app]
        superclasses:
          Engine.record_base: ApplicationRecord
      YAML

      config = described_class.load(root:)

      expect(described_class.current).to be(config)
      expect(SteepKit::Conventions.current).to be(config.conventions)
      expect(SteepKit::Conventions.current.superclass_for('Engine.record_base')).to eq('::ApplicationRecord')
    end

    it 'loads mixin rules with `for:` and backwards-compatible quoted `on:` from YAML' do
      lines = ['signature_paths: [app]', 'mixins:', '  aliases:', '    - for: Actions::Base', '      alias: call!', '      to: call',
               '  nested_classes:', "    - 'on': Actions::Async", '      name: Worker']
      write_manifest("#{lines.join("\n")}\n")

      config = described_class.load(root:)

      expect(config.conventions.aliases.map(&:on)).to eq(['::Actions::Base'])
      expect(config.conventions.nested_classes.map(&:on)).to eq(['::Actions::Async'])
    end

    it 'hints to use `for:` when YAML parses unquoted `on:` as boolean true' do
      write_manifest("signature_paths: [app]\nmixins:\n  aliases:\n    - on: Actions::Base\n      alias: call!\n      to: call\n")

      expect { described_class.load(root:) }.to raise_error(SteepKit::Error, /unknown keys: true.*use `for:`/)
    end

    it 'fails when no manifest exists' do
      expect { described_class.load(root:) }.to raise_error(SteepKit::Error, /does not exist/)
    end

    it 'fails on invalid YAML, including disabled aliases' do
      write_manifest("signature_paths: [\n")
      expect { described_class.load(root:) }.to raise_error(SteepKit::Error, /invalid steep-kit config/)

      write_manifest("signature_paths: &paths [app]\nchecked_paths: *paths\n")
      expect { described_class.load(root:) }.to raise_error(SteepKit::Error, /invalid steep-kit config/)
    end

    it 'fails when the document is not a mapping or has missing/unknown keys' do
      write_manifest("- app\n")
      expect { described_class.load(root:) }.to raise_error(SteepKit::Error, /must contain a mapping/)

      write_manifest("checked_paths: [app]\n")
      expect { described_class.load(root:) }.to raise_error(SteepKit::Error, /missing: signature_paths/)

      write_manifest("signature_paths: [app]\nextra: true\n")
      expect { described_class.load(root:) }.to raise_error(SteepKit::Error, /unknown keys: extra/)
    end
  end
end
