RSpec.describe SteepKit::Boundaries::StrayManifests do
  def stray_config(extra = '', packages: ['packs/*'], sources: ['{app,packs}/**/*.rb'])
    "signature_paths: [app]\nboundaries:\n  packages: #{packages.inspect}\n  sources: #{sources.inspect}\n#{extra}"
  end

  def outside_package(directory)
    "#{directory}/package.yml: #{directory} is not matched by boundaries.packages; delete the file, add a pattern that matches it, or exclude the files below it"
  end

  let(:inner_files) { base_files.merge('packs/a/inner/package.yml' => manifest, 'packs/a/inner/x.rb' => "class InnerX\nend\n") }

  it 'reports a manifest below a package that no pattern matches' do
    expect(boundary_errors(inner_files, config: stray_config)).to eq([outside_package('packs/a/inner')])
  end

  it 'lists the strays sorted by path, whatever order the scanned directories were found in' do
    files = base_files.merge(
      'cfg/package.yml' => manifest,
      'cfg/zz.rb' => "class M\nend\n",
      'cfg/z/package.yml' => manifest,
      'cfg/z/n.rb' => "class N\nend\n"
    )
    config = stray_config(sources: ['{app,cfg,packs}/**/*.rb'])

    expect(boundary_errors(files, config:)).to eq([outside_package('cfg'), outside_package('cfg/z')])
  end

  it 'reports a manifest at the repository root' do
    files = base_files.merge('package.yml' => manifest)

    expect(boundary_errors(files, config: stray_config)).to eq(['package.yml: the repository root is the host, not a package (a Packwerk leftover?); delete the file'])
  end

  it 'reports a manifest in a host directory that holds scanned files' do
    files = base_files.merge('app/package.yml' => manifest, 'app/m.rb' => "class M\nend\n")

    expect(boundary_errors(files, config: stray_config("  host: [app]\n"))).to eq([outside_package('app')])
  end

  it 'honours a nested package that a pattern matches' do
    files = inner_files.merge('packs/a/inner/package.yml' => manifest(['packs/b']), 'packs/a/inner/y.rb' => "class InnerY\n  Widget\n  Secret\nend\n")
    config = stray_config(packages: ['packs/*', 'packs/*/inner'])
    analysis = analyze_boundaries(files, config:)

    expect(analysis.errors).to eq([])
    expect(analysis.packages.owner('packs/a/inner/y.rb')).to eq('packs/a/inner')
    expect(analysis.violations.map(&:message)).to eq(['packs/a/inner/y.rb:3: Secret is private to packs/b (packs/b/models/secret.rb)'])
  end

  it 'does not honour the dependencies of the enclosing package inside a nested package' do
    files = inner_files.merge('packs/a/inner/y.rb' => "class InnerY\n  Widget\nend\n")
    config = stray_config(packages: ['packs/*', 'packs/*/inner'])

    expect(boundary_violations(files, config:)).to eq(['packs/a/inner/y.rb:2: Widget belongs to packs/b, which packs/a/inner does not depend on'])
  end

  it 'lets exclude remove the files below the manifest' do
    expect(boundary_errors(inner_files, config: stray_config("  exclude: ['packs/*/inner/**']\n"))).to eq([])
  end

  it 'reports a manifest in a fixture tree under a package' do
    files = base_files.merge('packs/a/spec/fixtures/p/package.yml' => manifest, 'packs/a/spec/fixtures/p/x.rb' => "class P\nend\n")

    expect(boundary_errors(files, config: stray_config)).to eq([outside_package('packs/a/spec/fixtures/p')])
    expect(boundary_errors(files, config: stray_config("  exclude: ['packs/*/spec/**']\n"))).to eq([])
  end

  it 'reports a manifest next to a scanned file outside packages and the host' do
    files = base_files.merge('config/package.yml' => manifest, 'config/x.rb' => "class X\nend\n")

    expect(boundary_errors(files, config: stray_config(sources: ['{app,config,packs}/**/*.rb']))).to eq([outside_package('config')])
  end

  it 'ignores a manifest in a directory with no scanned file below it' do
    expect(boundary_errors(base_files.merge('docs/package.yml' => manifest), config: stray_config)).to eq([])
  end

  it 'ignores a manifest whose directory holds only files that are not scanned' do
    files = base_files.merge('packs/a/inner/package.yml' => manifest, 'packs/a/inner/README.md' => "# Inner\n")

    expect(boundary_errors(files, config: stray_config("  host: []\n", sources: ['packs/**/*.rb']))).to eq([])
  end

  it 'reports a stray manifest that is a symlink whatever its target' do
    analysis = analyze_after(inner_files) do |root|
      root.join('packs/a/inner/package.yml').delete
      root.join('packs/a/inner/package.yml').make_symlink('../../b/package.yml')
    end

    expect(analysis.errors).to eq([outside_package('packs/a/inner')])
  end

  it 'ignores a directory named package.yml' do
    files = base_files.merge('packs/a/inner/package.yml/keep.txt' => 'x', 'packs/a/inner/x.rb' => "class InnerX\nend\n")

    expect(boundary_errors(files, config: stray_config)).to eq([])
  end

  it 'reports only the missing manifest of a nested pattern package' do
    files = base_files.merge('packs/a/inner/x.rb' => "class InnerX\nend\n")
    config = stray_config(packages: ['packs/*', 'packs/*/inner'])

    expect(boundary_errors(files, config:)).to eq(['packs/a/inner/package.yml: package.yml is missing'])
  end

  it 'lists every stray with the other errors, strays sorted by path' do
    files = inner_files.merge(
      'packs/b/spec/p/package.yml' => manifest,
      'packs/b/spec/p/y.rb' => "class P\nend\n",
      'packs/c/models/c.rb' => "class C\nend\n"
    )
    config = stray_config(packages: ['packs/a', 'packs/b', 'packs/c'])

    expect(boundary_errors(files, config:)).to eq(['packs/c/package.yml: package.yml is missing', outside_package('packs/a/inner'), outside_package('packs/b/spec/p')])
  end

  it 'reports a manifest in the directory that holds the package directories' do
    files = base_files.merge('packs/package.yml' => manifest)

    expect(boundary_errors(files, config: stray_config)).to eq([outside_package('packs')])
  end

  it 'never reads package_todo.yml or package.yaml' do
    files = base_files.merge('packs/a/package_todo.yml' => "---\n", 'packs/a/package.yaml' => "dependencies: []\n")

    expect(boundary_errors(files, config: stray_config)).to eq([])
  end

  it 'accepts the manifests of the discovered packages only' do
    expect(boundary_errors(base_files, config: stray_config)).to eq([])
  end

  it 'does not count a left-out file as a reason to look' do
    files = base_files.merge('bin/x/package.yml' => manifest, 'bin/x/run' => "#!/bin/sh\n")
    config = stray_config(sources: ['{app,packs}/**/*.rb', 'bin/*/run'])

    expect(boundary_errors(files, config:)).to eq([])
  end
end
