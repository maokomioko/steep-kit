RSpec.describe SteepKit::Boundaries::Analyzer do
  def mine(source)
    base_files.merge('packs/a/models/mine.rb' => source)
  end

  describe 'host directories' do
    let(:lib_files) { base_files.merge('lib/foo.rb' => "class Foo\nend\n", 'packs/a/models/user.rb' => "class User\n  X = Foo\nend\n") }

    it 'reports a misspelled entry although another entry exists' do
      expect(boundary_errors(lib_files, config: boundaries_config_with("  host: [app, lbi]\n"))).to eq(['boundaries.host lbi matches no directory'])
    end

    it 'reports every configured entry that does not exist' do
      expect(boundary_errors(base_files, config: boundaries_config_with("  host: [apps, libs]\n"))).to eq(
        ['boundaries.host apps matches no directory', 'boundaries.host libs matches no directory']
      )
    end

    it 'reports an entry written with a glob character and says globs are not supported' do
      expect(boundary_errors(base_files, config: boundaries_config_with("  host: ['app*']\n"))).to eq(['boundaries.host app* matches no directory (globs are not supported)'])
    end

    it 'does not require the default host entries to exist' do
      no_host = base_files.reject { |path, _| path.start_with?('app/') }

      expect(boundary_errors(no_host)).to eq([])
      expect(boundary_errors(base_files.merge('lib/foo.rb' => "class Foo\nend\n"))).to eq([])
    end

    it 'requires every entry the user wrote, even one that equals a default' do
      files = base_files.merge('packs/a/models/user.rb' => "class User\nend\n")

      expect(boundary_errors(files, config: boundaries_config_with("  host: [app, lib]\n"))).to eq(['boundaries.host lib matches no directory'])
    end

    it 'allows an explicit empty host list for pure-packs repos' do
      files = {
        'packs/a/package.yml' => manifest(['packs/b']), 'packs/a/models/user.rb' => "class User\n  X = Widget\nend\n",
        'packs/b/package.yml' => manifest, 'packs/b/public/models/widget.rb' => "class Widget\nend\n"
      }
      config = "signature_paths: []\nboundaries:\n  packages: [packs/*]\n  sources: ['packs/**/*.rb']\n  host: []\n"

      expect(boundary_errors(files, config:)).to eq([])
      expect(boundary_violations(files, config:)).to eq([])
    end

    it 'keeps a sibling directory that shares a package name prefix in the host' do
      files = {
        'packs/a/package.yml' => manifest, 'packs/a/models/a_base.rb' => "class ABase\nend\n",
        'packs/b/package.yml' => manifest, 'packs/b/public/models/widget.rb' => "class Widget\nend\n",
        'packs/ab/x.rb' => "class Ab\n  X = Widget\nend\n"
      }
      config = "signature_paths: [app]\nboundaries:\n  packages: [packs/a, packs/b]\n  sources: ['packs/**/*.rb']\n  host: [packs/ab]\n"

      expect(boundary_violations(files, config:)).to eq([])
    end
  end

  describe 'settings' do
    it 'accepts an empty exclude list' do
      expect(boundary_errors(base_files, config: boundaries_config_with("  exclude: []\n"))).to eq([])
    end
  end

  describe 'coverage' do
    it 'reports a package whose only scanned files lie in a sibling directory with the same prefix' do
      files = base_files.merge('packs/c/package.yml' => manifest, 'packs/cc/package.yml' => manifest, 'packs/cc/models/cc_base.rb' => "class CcBase\nend\n")

      expect(boundary_errors(files)).to eq(['package packs/c has no scanned files; check boundaries.sources'])
    end

    it 'reports a parent package whose only scanned files belong to a nested package' do
      files = base_files.merge('packs/c/package.yml' => manifest, 'packs/c/inner/package.yml' => manifest, 'packs/c/inner/models/in.rb' => "class In\nend\n")
      config = "signature_paths: [app]\nboundaries:\n  packages: [packs/*, packs/c/inner]\n  sources: ['{app,packs}/**/*.rb']\n"

      expect(boundary_errors(files, config:)).to eq(['package packs/c has no scanned files; check boundaries.sources'])
    end

    it 'reports 3 owners accurately when three files define the same constant' do
      files = base_files.merge('packs/a/models/widget.rb' => "class Widget\nend\n", 'app/models/widget.rb' => "class Widget\nend\n")

      expect(boundary_errors(files)).to eq(['Widget has 3 owners: app/models/widget.rb, packs/a/models/widget.rb, packs/b/public/models/widget.rb'])
    end
  end

  describe 'packages' do
    it 'gives a file to the deepest package' do
      files = base_files.merge('packs/a/inner/package.yml' => manifest, 'packs/a/inner/models/inner.rb' => "class Inner\n  X = Widget\nend\n")
      config = "signature_paths: [app]\nboundaries:\n  packages: [packs/a, packs/a/inner, packs/b]\n  sources: ['{app,packs}/**/*.rb']\n"

      expect(boundary_violations(files, config:)).to eq(['packs/a/inner/models/inner.rb:2: Widget belongs to packs/b, which packs/a/inner does not depend on'])
    end

    it 'does not treat a sibling of the public directory as public' do
      files = base_files.merge('packs/b/publicity/gadget.rb' => "class Gadget\nend\n", 'packs/a/models/mine.rb' => "class Mine\n  X = Gadget\nend\n")

      expect(boundary_violations(files)).to eq(['packs/a/models/mine.rb:2: Gadget is private to packs/b (packs/b/publicity/gadget.rb)'])
    end

    it 'matches package and public prefixes only from the start of the path' do
      packages = SteepKit::Boundaries::Packages.new(dependencies: { 'packs/b' => [] }, visible_to: {}, public_path: 'public')

      expect(packages.owner('app/packs/b/widget.rb')).to eq(SteepKit::Boundaries::HOST)
      expect(packages.public?('packs/b/internal/packs/b/public/x.rb')).to be(false)
    end

    it 'checks visible_to against the referencing package, not the owner' do
      files = base_files.merge(
        'packs/a/package.yml' => manifest, 'packs/b/package.yml' => manifest(visible_to: ['packs/b']),
        'app/models/host_user.rb' => "class HostUser\n  X = Widget\nend\n"
      )

      expect(boundary_violations(files)).to eq(['app/models/host_user.rb:2: Widget belongs to packs/b, which is not visible to the host'])
    end

    it 'reads a declared dependency in one direction' do
      files = base_files.merge('packs/a/package.yml' => manifest, 'packs/b/package.yml' => manifest(['packs/a']), 'packs/a/models/mine.rb' => "class Mine\n  X = Widget\nend\n")

      expect(boundary_violations(files)).to eq(['packs/a/models/mine.rb:2: Widget belongs to packs/b, which packs/a does not depend on'])
    end
  end

  describe 'results' do
    it 'does not judge anything while there are errors' do
      analysis = analyze_boundaries(mine("class Mine\n  X = Secret\nend\n").merge('packs/b/package.yml' => "dependencies: 5\n"))

      expect([analysis.errors.size, analysis.violations, analysis.references]).to eq([1, [], []])
    end

    it 'reports one violation per reason for a constant named twice on a line' do
      expect(boundary_violations(mine("class Mine\n  X = [Secret, 'Secret'.constantize]\nend\n")).size).to eq(1)
    end

    it 'reports each constant on a line' do
      files = mine("class Mine\n  X = [Secret, Other]\nend\n").merge('packs/b/models/other.rb' => "class Other\nend\n")

      expect(boundary_violations(files).size).to eq(2)
    end

    it 'counts a repeated reference once' do
      status, stdout, = run_boundaries(mine("class Mine\n  X = [Widget, Widget]\nend\n"))

      expect([status, stdout]).to eq([0, "lint-boundaries: 1 cross-package references respect the boundaries of 2 packages\n"])
    end

    it 'counts cross-package references only in the summary' do
      stdout = run_boundaries(mine("class Mine\n  X = ABase\n  Y = Widget\nend\n"))[1]

      expect(stdout).to include(': 1 cross-package references')
    end

    it 'reports a nesting header and a reopening header with their own kinds' do
      source = "class Widget::Extra\nend\n\nclass Widget\n  def x; end\nend\n"
      analysis = analyze_boundaries(mine(source))
      found = analysis.references.select { |reference| reference.path == 'packs/a/models/mine.rb' }

      expect(found.map { |reference| [reference.line, reference.kind] }).to eq([[1, :nesting], [4, :definition]])
      expect(found.map(&:reopening?)).to eq([false, true])
    end

    it 'orders references on one line by kind' do
      analysis = analyze_boundaries(mine("class Mine\n  X = ['Widget'.constantize, Widget]\nend\n"))

      expect(analysis.references.select { |reference| reference.path == 'packs/a/models/mine.rb' }.map(&:kind)).to eq(%i[constant string])
    end

    it 'keeps same-package references' do
      analysis = analyze_boundaries(mine("class Mine\n  X = ABase\nend\n"))

      expect(analysis.references.map(&:constant)).to include('ABase')
    end

    it 'lists manifest errors before source errors' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: 5\n", 'packs/a/models/bad.rb' => "class Bad\n  X = ;\nend\n")

      expect(boundary_errors(files).map { |error| error[/\A[^:]+/] }).to eq(%w[packs/b/package.yml packs/a/models/bad.rb])
    end
  end

  describe 'templates' do
    def template(source)
      base_files.merge('packs/a/views/x.html.erb' => source)
    end

    it 'never reports a line below 1' do
      expect(boundary_errors(template("<% if x %>\n"))).to all(match(/x\.html\.erb:[1-9]/))
    end

    it 'treats module/class definitions inside ERB tags as syntax errors' do
      expect(boundary_errors(template("<% module Shop; end %>\n"))).to match([%r{\Apacks/a/views/x\.html\.erb:1: syntax error:}])
    end

    it 'flags reopenings inside a singleton class in ERB without owning constants' do
      expect(refs("<% class << Object; Shop::X = 1; end %>\n", path: 'packs/a/views/x.html.erb'))
        .to eq(['packs/a/views/x.html.erb:1 Shop -> packs/b (definition)'])
    end

    it 'reads a double-equals tag' do
      expect(refs("<%== Widget %>\n", files: base_files, path: 'packs/a/views/x.html.erb')).to eq(['packs/a/views/x.html.erb:1 Widget -> packs/b (constant)'])
    end

    it 'reads trim-mode tags' do
      source = "<%- if flag -%>\n<%= Widget %>\n<%- end -%>\n"

      expect(refs(source, files: base_files, path: 'packs/a/views/x.html.erb')).to eq(['packs/a/views/x.html.erb:2 Widget -> packs/b (constant)'])
    end

    it 'reads a tag that spans lines' do
      expect(refs("<%\n  x = Widget\n%>\n", files: base_files, path: 'packs/a/views/x.html.erb')).to eq(['packs/a/views/x.html.erb:2 Widget -> packs/b (constant)'])
    end

    it 'numbers an unterminated tag from the whole template' do
      expect(boundary_errors(template("one\n<%= a %>\nthree\n<% oops\n"))).to eq(['packs/a/views/x.html.erb:4: syntax error: unterminated ERB tag'])
    end
  end

  describe 'require resolution' do
    it 'checks require_relative to non-host files and plain requires into the lib of the host' do
      files = base_files.merge(
        'script/helper.rb' => "HELPER = 1\n",
        'lib/host_tool.rb' => "HOST_TOOL = 1\n",
        'packs/a/models/mine.rb' => "require 'host_tool'\nrequire_relative '../../../script/helper'\n"
      )

      expect(boundary_violations(files)).to eq(
        [
          'packs/a/models/mine.rb:1: lib/host_tool.rb belongs to the host, which packages cannot reference',
          'packs/a/models/mine.rb:2: script/helper.rb belongs to the host, which packages cannot reference'
        ]
      )
    end

    it 'does not resolve a plain require against the repository root' do
      files = base_files.merge(
        'lib/host_tool.rb' => "HOST_TOOL = 1\n",
        'packs/a/models/mine.rb' => "require 'lib/host_tool'\nrequire 'app/models/host_base'\nrequire 'packs/b/models/secret'\n"
      )

      expect(boundary_violations(files)).to eq([])
    end

    it 'ignores a plain require of a host file outside the configured host directories' do
      files = base_files.merge('lib/host_tool.rb' => "HOST_TOOL = 1\n", 'packs/a/models/mine.rb' => "require 'host_tool'\n")
      config = boundaries_config_with("  host: [app]\n")

      expect(boundary_violations(files, config:)).to eq([])
    end

    it 'resolves a plain require against the lib and public/lib of every package' do
      files = base_files.merge(
        'packs/b/lib/private_tool.rb' => "PRIVATE_TOOL = 1\n",
        'packs/b/public/lib/open_tool.rb' => "OPEN_TOOL = 1\n",
        'packs/a/models/mine.rb' => "require 'private_tool'\nrequire 'open_tool.rb'\n"
      )

      expect(boundary_violations(files)).to eq(['packs/a/models/mine.rb:1: packs/b/lib/private_tool.rb is private to packs/b'])
    end

    it 'makes one reference for every lib root that holds the required file' do
      files = base_files.merge(
        'packs/b/lib/tool.rb' => "TOOL_B = 1\n",
        'packs/b/public/lib/tool.rb' => "TOOL_PUBLIC = 1\n",
        'lib/tool.rb' => "TOOL_HOST = 1\n",
        'packs/a/models/mine.rb' => "require 'tool'\n"
      )

      expect(boundary_violations(files)).to eq(
        [
          'packs/a/models/mine.rb:1: lib/tool.rb belongs to the host, which packages cannot reference',
          'packs/a/models/mine.rb:1: packs/b/lib/tool.rb is private to packs/b'
        ]
      )
    end

    it 'follows boundaries.public_path for the public lib root' do
      files = base_files.merge(
        'packs/b/api/lib/open_tool.rb' => "OPEN_TOOL = 1\n",
        'packs/b/lib/closed_tool.rb' => "CLOSED_TOOL = 1\n",
        'packs/b/public/lib/stale_tool.rb' => "STALE_TOOL = 1\n",
        'packs/a/models/mine.rb' => "require 'open_tool'\nrequire 'closed_tool'\nrequire 'stale_tool'\n"
      )

      expect(boundary_violations(files, config: boundaries_config_with("  public_path: api\n")))
        .to eq(['packs/a/models/mine.rb:2: packs/b/lib/closed_tool.rb is private to packs/b'])
    end

    it 'resolves a plain require against the public lib of a package the caller does not depend on' do
      files = base_files.merge(
        'packs/a/public/lib/a_tool.rb' => "A_TOOL = 1\n",
        'packs/b/models/other.rb' => "require 'a_tool'\n"
      )

      expect(boundary_violations(files)).to eq(['packs/b/models/other.rb:1: packs/a/public/lib/a_tool.rb belongs to packs/a, which packs/b does not depend on'])
    end

    it 'ignores a plain require that starts with a dot or holds a .. segment' do
      files = base_files.merge('lib/host_tool.rb' => "HOST_TOOL = 1\n", 'packs/a/models/mine.rb' => "require './host_tool'\nrequire 'zzz/../host_tool'\n")

      expect(boundary_violations(files)).to eq([])
    end

    it 'ignores a plain require that reaches a file outside the repository through a link' do
      Dir.mktmpdir do |outside|
        Pathname(outside).join('ext.rb').write("X = 1\n")
        config = boundaries_config_with("  exclude: ['packs/b/lib/**']\n")
        analysis = analyze_after(mine("require 'ext'\n"), config:) do |root|
          root.join('packs/b/lib').mkpath
          root.join('packs/b/lib/ext.rb').make_symlink(Pathname(outside).join('ext.rb'))
        end

        expect(analysis.errors).to eq([])
        expect(analysis.violations).to eq([])
      end
    end

    it 'follows a require_relative to an extensionless file, before the same name with .rb' do
      files = mine("require_relative '../../../bin/tool'\nrequire_relative '../../../bin/twin'\n").merge(
        'bin/tool' => "TOOL = 1\n",
        'bin/twin' => "TWIN = 1\n",
        'bin/twin.rb' => "TWIN_RB = 1\n"
      )
      config = boundaries_config_with("  host: [app, bin]\n").sub('{app,config,lib,packs}', '{app,bin,config,lib,packs}')

      expect(boundary_violations(files, config:)).to eq(
        [
          'packs/a/models/mine.rb:1: bin/tool belongs to the host, which packages cannot reference',
          'packs/a/models/mine.rb:2: bin/twin belongs to the host, which packages cannot reference'
        ]
      )
    end

    it 'ignores a plain require of a path that exists under no lib root' do
      files = base_files.merge('packs/b/models/other.rb' => "OTHER = 1\n", 'packs/a/models/mine.rb' => "require 'other'\nrequire 'json'\n")

      expect(boundary_violations(files)).to eq([])
    end

    it 'ignores relative-escaping, dot, directory, and absolute plain requires' do
      source = "require '/etc/passwd'\nrequire './packs/b/models/secret'\nrequire 'packs/a/../b/models/secret'\n" \
        "require_relative '.'\nrequire_relative '..'\nrequire_relative '../../../../outside'\nrequire_relative '../../b/models'\n"

      expect(boundary_violations(mine(source))).to eq([])
    end

    it 'ignores a require_relative symlink escaping the repository root' do
      Dir.mktmpdir do |outside|
        Pathname(outside).join('ext.rb').write("X = 1\n")
        files = mine("require_relative 'ext'\n")
        analysis = analyze_after(files) { |root| root.join('packs/a/models/ext.rb').make_symlink(Pathname(outside).join('ext.rb')) }

        expect(analysis.errors).to eq(['packs/a/models/ext.rb: resolves outside the repository root'])
        expect(analysis.violations).to eq([])
      end
    end

    it 'does not treat same-package require_relative or reopening in a public file as a public API leak' do
      files = base_files.merge('packs/b/public/models/exposed.rb' => "require_relative '../../models/secret'\nclass Secret\nend\n")

      expect(boundary_violations(files)).to eq([])
    end
  end
end
