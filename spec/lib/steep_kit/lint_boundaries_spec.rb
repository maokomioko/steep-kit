RSpec.describe SteepKit::LintBoundaries do
  def violations_for(source, files: base_files, path: 'packs/a/models/user.rb')
    _, _, stderr = run_boundaries(files.merge(path => source))
    stderr
  end

  describe 'output' do
    it 'reports the cross-package references and packages checked on success' do
      status, stdout, stderr = run_boundaries(base_files.merge('packs/a/models/user.rb' => "class User\n  def x = Widget\nend\n"))

      expect(status).to eq(0)
      expect(stdout).to eq("lint-boundaries: 1 cross-package references respect the boundaries of 2 packages\n")
      expect(stderr).to be_empty
    end

    it 'lists violations sorted by path and line with a count' do
      files = base_files.merge('packs/a/z.rb' => "class Z\n  Secret\nend\n", 'packs/a/a.rb' => "class A\n  Secret\n  Secret\nend\n")
      status, stdout, stderr = run_boundaries(files)

      expect(status).to eq(1)
      expect(stdout).to be_empty
      expect(stderr.lines.first).to eq("lint-boundaries: 3 violation(s):\n")
      expect(stderr.lines.drop(1).map { |line| line[/\S+/] }).to eq(%w[packs/a/a.rb:2: packs/a/a.rb:3: packs/a/z.rb:2:])
    end
  end

  describe 'violations' do
    it 'rejects a package that does not declare the dependency' do
      files = base_files.merge('packs/a/package.yml' => manifest)

      expect(violations_for("class User\n  Widget\nend\n", files:))
        .to include('packs/a/models/user.rb:2: Widget belongs to packs/b, which packs/a does not depend on')
    end

    it 'rejects private constants of a declared dependency' do
      expect(violations_for("class User\n  Secret\nend\n"))
        .to include('packs/a/models/user.rb:2: Secret is private to packs/b (packs/b/models/secret.rb)')
    end

    it 'rejects packages missing from visible_to' do
      files = base_files.merge('packs/a/package.yml' => manifest, 'packs/b/package.yml' => manifest(visible_to: ['packs/c'])).merge(package_files('c'))
      stderr = violations_for("class User\n  Widget\nend\n", files:)

      expect(stderr).to include('packs/a/models/user.rb:2: Widget belongs to packs/b, which is not visible to packs/a')
    end

    it 'rejects packages referencing a host constant' do
      files = base_files.merge('app/models/application_record.rb' => "class ApplicationRecord\nend\n")

      expect(violations_for("class User < ApplicationRecord\nend\n", files:))
        .to include('packs/a/models/user.rb:1: ApplicationRecord belongs to the host, which packages cannot reference')
    end

    it 'reports every rule a single reference breaks' do
      files = base_files.merge('packs/a/package.yml' => manifest)
      stderr = violations_for("class User\n  Secret\nend\n", files:)

      expect(stderr).to include('lint-boundaries: 2 violation(s):', 'which packs/a does not depend on', 'is private to packs/b')
    end

    it 'reports one violation for a constant mentioned twice on one line' do
      expect(violations_for("class User\n  X = [Secret, Secret]\nend\n").scan('is private').size).to eq(1)
    end

    it 'lets a rake task in a package mention a constant without owning it' do
      files = base_files.merge('packs/b/lib/tasks/widget.rake' => "module Widget\n  X = 1\nend\n")

      expect(run_boundaries(files).first).to eq(0)
    end

    it 'finds a reference after a Ruby comment closing an ERB tag' do
      files = base_files.merge('packs/a/views/e.html.erb' => "<% x = 1 # note %> <%= Secret %>\n")

      expect(run_boundaries(files)[2]).to include('packs/a/views/e.html.erb:1: Secret is private to packs/b')
    end

    it 'treats an absent visible_to as visible to everyone and an empty one as visible to nobody' do
      page = base_files.merge('app/models/page.rb' => "class Page\n  Widget\nend\n")
      closed_status, _, stderr = run_boundaries(page.merge('packs/a/package.yml' => manifest, 'packs/b/package.yml' => manifest(visible_to: [])))

      expect(run_boundaries(page).first).to eq(0)
      expect(closed_status).to eq(1)
      expect(stderr).to include('which is not visible to the host')
    end

    it 'lets the host use public constants only, and only where visible_to allows it' do
      host = ->(source) { run_boundaries(base_files.merge('app/models/page.rb' => source)) }

      expect(host.call("class Page\n  Widget\nend\n").first).to eq(0)
      status, _, stderr = host.call("class Page\n  Secret\nend\n")
      expect(status).to eq(1)
      expect(stderr).to include('app/models/page.rb:2: Secret is private to packs/b')
    end

    it 'hides packages from the host unless visible_to lists a dot' do
      hidden = base_files.merge('packs/b/package.yml' => manifest(visible_to: ['packs/a']), 'app/models/page.rb' => "class Page\n  Widget\nend\n")
      shown = hidden.merge('packs/b/package.yml' => manifest(visible_to: ['packs/a', '.']))

      expect(run_boundaries(hidden)[2]).to include('Widget belongs to packs/b, which is not visible to the host')
      expect(run_boundaries(shown).first).to eq(0)
    end

    it 'does not make the host own constants a config file reopens' do
      files = base_files.merge('config/initializers/faraday.rb' => "module Faraday\n  class Error\n  end\nend\n")

      expect(violations_for("class User\n  Faraday::Error\nend\n", files:)).to be_empty
    end

    it 'rejects reopening or mutating another package constant even when it is public' do
      source = "class Widget\nend\nWidget::EXTRA = 1\nWidget.const_set(:PATCH, 2)\n"

      expect(violations_for(source)).to include(
        'packs/a/models/user.rb:1: Widget belongs to packs/b and cannot be reopened from packs/a',
        'packs/a/models/user.rb:3: Widget belongs to packs/b and cannot be reopened from packs/a',
        'packs/a/models/user.rb:4: Widget belongs to packs/b and cannot be reopened from packs/a'
      )
    end

    it 'allows nesting a new class under a namespace of a declared, visible dependency' do
      expect(run_boundaries(shop_files.merge('packs/a/models/mine.rb' => "class Shop::Extra\nend\n")).first).to eq(0)
      expect(run_boundaries(shop_files.merge('packs/a/models/mine.rb' => "module Shop\n  class Extra\n  end\nend\n")).first).to eq(0)
    end

    it 'rejects nesting under a namespace of a package that is not declared' do
      files = shop_files.merge('packs/a/package.yml' => manifest)

      expect(violations_for("class Shop::Extra\nend\n", files:))
        .to include('packs/a/models/user.rb:1: Shop belongs to packs/b, which packs/a does not depend on')
    end

    it 'rejects nesting under a private namespace' do
      files = shop_files.merge('packs/b/models/hidden.rb' => "module Hidden\nend\n")

      expect(violations_for("class Hidden::Extra\nend\n", files:))
        .to include('packs/a/models/user.rb:1: Hidden is private to packs/b')
    end

    it 'rejects nesting under a namespace of a package that is not visible' do
      files = shop_files.merge('packs/a/package.yml' => manifest, 'packs/b/package.yml' => manifest(visible_to: ['packs/c'])).merge(package_files('c'))

      expect(violations_for("class Shop::Extra\nend\n", files:))
        .to include('packs/a/models/user.rb:1: Shop belongs to packs/b, which is not visible to packs/a')
    end

    it 'rejects a block header that adds members to a foreign namespace' do
      expect(violations_for("module Shop\n  def self.x; end\n  class Extra\n  end\nend\n", files: shop_files))
        .to include('packs/a/models/user.rb:1: Shop belongs to packs/b and cannot be reopened from packs/a')
    end

    it 'rejects an empty reopening of a foreign namespace' do
      expect(violations_for("module Shop\nend\n", files: shop_files))
        .to include('packs/a/models/user.rb:1: Shop belongs to packs/b and cannot be reopened from packs/a')
    end

    it 'allows the host to nest under a package namespace but not to add members to it' do
      nesting = shop_files.merge('app/models/extra.rb' => "class Shop::Extra\nend\n")
      adding = shop_files.merge('app/models/extra.rb' => "module Shop\n  include Comparable\nend\n")

      expect(run_boundaries(nesting).first).to eq(0)
      expect(run_boundaries(adding)[2]).to include('app/models/extra.rb:1: Shop belongs to packs/b and cannot be reopened from the host')
    end

    it 'rejects the host reopening a package constant while allowing same-package reopening and subclassing' do
      host_reopen = base_files.merge('app/models/patch.rb' => "class Widget\nend\n")
      allowed = base_files.merge('packs/b/models/widget_ext.rb' => "class Widget\nend\n", 'packs/a/models/sub.rb' => "class Sub < Widget\nend\n")

      expect(run_boundaries(host_reopen)[2]).to include('app/models/patch.rb:1: Widget belongs to packs/b and cannot be reopened from the host')
      expect(run_boundaries(allowed).first).to eq(0)
    end
  end

  describe 'manifest and graph errors' do
    def errors_for(files)
      status, stdout, stderr = run_boundaries(files)
      expect([status, stdout]).to eq([1, ''])
      stderr
    end

    it 'requires a package.yml in every package directory' do
      expect(errors_for(base_files.merge('packs/c/models/thing.rb' => "class Thing\nend\n")))
        .to include('lint-boundaries: 1 error(s):', 'packs/c/package.yml: package.yml is missing')
    end

    it 'requires the manifest to be a mapping' do
      expect(errors_for(base_files.merge('packs/a/package.yml' => "- packs/b\n"))).to include('packs/a/package.yml: manifest must be a mapping')
    end

    it 'requires a dependencies key' do
      expect(errors_for(base_files.merge('packs/a/package.yml' => "visible_to: []\n"))).to include('packs/a/package.yml: missing dependencies')
    end

    it 'rejects unknown manifest keys' do
      files = base_files.merge('packs/a/package.yml' => "dependencies: []\nenforce_privacy: true\n")

      expect(errors_for(files)).to include('packs/a/package.yml: unknown keys: enforce_privacy')
    end

    it 'rejects non-array values and non-string or empty entries' do
      expect(errors_for(base_files.merge('packs/a/package.yml' => "dependencies: packs/b\n"))).to include('dependencies must be an array')
      expect(errors_for(base_files.merge('packs/a/package.yml' => "dependencies: [1]\n"))).to include('dependencies entries must be non-empty strings')
      expect(errors_for(base_files.merge('packs/a/package.yml' => "dependencies: ['']\n"))).to include('dependencies entries must be non-empty strings')
    end

    it 'rejects duplicate entries' do
      expect(errors_for(base_files.merge('packs/a/package.yml' => manifest(%w[packs/b packs/b]))))
        .to include('packs/a/package.yml: dependencies lists packs/b more than once')
    end

    it 'rejects dependencies on unknown packages, the host and itself' do
      expect(errors_for(base_files.merge('packs/a/package.yml' => manifest(['packs/zzz'])))).to include('dependency packs/zzz is not a discovered package')
      expect(errors_for(base_files.merge('packs/a/package.yml' => manifest(['.'])))).to include('packages cannot depend on the host (.)')
      expect(errors_for(base_files.merge('packs/a/package.yml' => manifest(['packs/a'])))).to include('packs/a cannot depend on itself')
    end

    it 'rejects a dependency on a package that hides itself from the declaring package' do
      files = base_files.merge('packs/b/package.yml' => manifest(visible_to: ['.']))

      expect(errors_for(files)).to include('packs/a/package.yml: dependency packs/b is not visible to packs/a: add packs/a to packs/b\'s visible_to or drop the dependency')
    end

    it 'rejects visible_to entries that are not packages' do
      expect(errors_for(base_files.merge('packs/b/package.yml' => manifest(visible_to: ['packs/zzz']))))
        .to include('packs/b/package.yml: visible_to entry packs/zzz is not a discovered package')
    end

    it 'prints one cycle per strongly connected component' do
      files = base_files.merge('packs/b/package.yml' => manifest(['packs/a'])).merge(package_files('c', ['packs/c2']), package_files('c2', ['packs/c']))

      expect(errors_for(files)).to include('lint-boundaries: 2 error(s):', 'dependency cycle: packs/a -> packs/b -> packs/a', 'dependency cycle: packs/c -> packs/c2 -> packs/c')
    end

    it 'fails when a packages pattern matches nothing' do
      status, _, stderr = run_boundaries(base_files, config: boundaries_config.sub('packs/*', 'engines/*'))

      expect(status).to eq(1)
      expect(stderr).to include('boundaries.packages engines/* matches no directory')
    end

    it 'prints the real cycle when a package also lists itself' do
      files = base_files.merge('packs/a/package.yml' => manifest(%w[packs/a packs/b]), 'packs/b/package.yml' => manifest(['packs/a']))

      expect(errors_for(files)).to include('packs/a cannot depend on itself', 'dependency cycle: packs/a -> packs/b -> packs/a')
    end

    it 'does not judge references while errors exist' do
      files = base_files.merge('packs/a/package.yml' => "dependencies: []\nbogus: 1\n", 'packs/a/models/user.rb' => "class User\n  Secret\nend\n")
      stderr = errors_for(files)

      expect(stderr).to include('1 error(s):')
      expect(stderr).not_to include('violation')
    end
  end

  describe 'source errors' do
    it 'fails closed when no source matches' do
      status, _, stderr = run_boundaries(base_files, config: boundaries_config.sub('{app,config,lib,packs}/**/*.{rb,rake,erb}', 'nothing/**/*.rb'))

      expect(status).to eq(1)
      expect(stderr).to include('boundaries.sources matched no files')
    end

    it 'reports two owners of one constant' do
      files = base_files.merge('packs/a/models/widget.rb' => "class Widget\nend\n")

      expect(run_boundaries(files)[2]).to include('Widget has two owners: packs/a/models/widget.rb, packs/b/public/models/widget.rb')
    end

    it 'reports Ruby syntax errors with the file and line' do
      expect(run_boundaries(base_files.merge('packs/a/models/bad.rb' => "class Bad\n  def\nend\n"))[2]).to match(%r{packs/a/models/bad\.rb:\d+: syntax error: })
    end

    it 'reports ERB syntax errors at template lines' do
      stderr = run_boundaries(base_files.merge('app/views/x.html.erb' => "<p>ok</p>\n<%= foo( %>\n"))[2]

      expect(stderr).to include('app/views/x.html.erb:2: syntax error: ')
    end

    it 'does not scan files excluded by boundaries.exclude' do
      config = "#{boundaries_config}  exclude:\n    - 'packs/*/spec/**'\n"
      files = base_files.merge('packs/a/spec/bad_spec.rb' => "class Bad\n  def\nend\n")

      expect(run_boundaries(files, config:).first).to eq(0)
    end

    it 'reports a missing inflections file' do
      config = "#{boundaries_config}  inflections: config/inflections.rb\n"

      expect(run_boundaries(base_files, config:)[2]).to include('boundaries.inflections does not exist: config/inflections.rb')
    end

    it 'reads sources written with a leading ./ as the same repository paths' do
      config = boundaries_config.sub("'{app", "'./{app")
      files = base_files.merge('packs/a/models/user.rb' => "class User\n  Secret\nend\n")
      status, _, stderr = run_boundaries(files, config:)

      expect(status).to eq(1)
      expect(stderr).to include('packs/a/models/user.rb:2: Secret is private to packs/b')
    end

    it 'fails when a host directory does not exist' do
      status, _, stderr = run_boundaries(base_files, config: "#{boundaries_config}  host: [apps]\n")

      expect(status).to eq(1)
      expect(stderr).to include('boundaries.host apps matches no directory')
    end

    it 'reads a host directory written with a trailing slash' do
      files = base_files.merge('packs/a/models/user.rb' => "class User\n  HostBase\nend\n")
      _, _, stderr = run_boundaries(files, config: "#{boundaries_config}  host: ['app/']\n")

      expect(stderr).to include('packs/a/models/user.rb:2: HostBase belongs to the host')
    end

    it 'fails when a package has no scanned file' do
      files = base_files.merge('packs/c/package.yml' => manifest)

      expect(run_boundaries(files)[2]).to include('package packs/c has no scanned files; check boundaries.sources')
    end

    it 'fails when one of several source patterns matches nothing' do
      config = boundaries_config.sub("sources:\n", "sources:\n    - 'pack/**/*.rb'\n")

      expect(run_boundaries(base_files, config:)[2]).to include('boundaries.sources pack/**/*.rb matches no file')
    end

    it 'reports a broken symlink and a symlink leaving the repository instead of skipping them' do
      with_fixture(base_files, boundaries_config) do |root|
        root.join('packs/a/broken.rb').make_symlink('missing.rb')
        root.join('packs/a/outside.rb').make_symlink('/etc/hosts')
        stderr = StringIO.new
        described_class.new(config: SteepKit::Config.load(root:), stdout: StringIO.new, stderr:).run

        expect(stderr.string).to include('packs/a/broken.rb: is not a readable file', 'packs/a/outside.rb: resolves outside the repository root')
      end
    end

    it 'reports a template with an unterminated tag' do
      stderr = run_boundaries(base_files.merge('app/views/x.html.erb' => "<p>ok</p>\n<%= Secret\n"))[2]

      expect(stderr).to include('app/views/x.html.erb:2: syntax error: unterminated ERB tag')
    end

    it 'reports a template that is not valid UTF-8' do
      stderr = run_boundaries(base_files.merge('app/views/x.html.erb' => "\xff <%= Secret %>\n".b))[2]

      expect(stderr).to include('app/views/x.html.erb: invalid UTF-8')
    end

    it 'reports a manifest that is not valid YAML' do
      expect(run_boundaries(base_files.merge('packs/a/package.yml' => "dependencies: [\n"))[2]).to include('packs/a/package.yml: invalid YAML')
    end
  end
end
