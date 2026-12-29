RSpec.describe SteepKit::Boundaries::Sources do
  def sources_config(patterns)
    "signature_paths: [app]\nboundaries:\n  packages: [packs/*]\n  sources: #{patterns.inspect}\n"
  end

  it 'reports a pattern that matches only directories' do
    files = base_files.merge('config/initializers/x.rb' => "class X\n  Secret\nend\n")

    expect(boundary_errors(files, config: sources_config(['{app,packs}/**/*.rb', 'config']))).to eq(['boundaries.sources config matches no file (fix or remove the pattern)'])
    expect(boundary_errors(files, config: sources_config(['{app,packs}/**/*.rb', 'config/*']))).to eq(['boundaries.sources config/* matches no file (fix or remove the pattern)'])
  end

  it 'reports a duplicated pattern that matches nothing once' do
    config = sources_config(['{app,packs}/**/*.rb', 'nowhere/*.rb', 'nowhere/*.rb'])

    expect(boundary_errors(base_files, config:)).to eq(['boundaries.sources nowhere/*.rb matches no file (fix or remove the pattern)'])
  end

  it 'lists each file once when patterns overlap' do
    config = sources_config(['packs/**/*.rb', 'packs/a/**/*.rb', 'app/**/*.rb'])
    files = analyze_boundaries(base_files, config:).files

    expect(files).to eq(files.uniq)
    expect(files).not_to be_empty
  end

  it 'lists files sorted whatever the pattern order' do
    config = sources_config(['packs/b/**/*.rb', 'packs/a/**/*.rb', 'app/**/*.rb'])

    expect(analyze_boundaries(base_files, config:).files).to eq(%w[app/models/host_base.rb packs/a/models/a_base.rb packs/b/models/secret.rb packs/b/public/models/widget.rb])
  end

  it 'skips a directory that matches a pattern next to files that match it' do
    expect(boundary_errors(base_files.merge('packs/a/models/legacy.rb/keep.txt' => 'x'))).to eq([])
  end

  it 'excludes a literal directory' do
    files = base_files.merge('packs/a/legacy/old.rb' => "class Old\n  X = ;\nend\n")

    expect(boundary_errors(files, config: boundaries_config_with("  exclude:\n    - packs/a/legacy\n"))).to eq([])
  end

  it 'reports a device file as not readable' do
    analysis = analyze_after(base_files) { |root| root.join('packs/a/models/null.rb').make_symlink(File::NULL) }

    expect(analysis.errors).to eq(['packs/a/models/null.rb: is not a readable file'])
  end

  it 'reports a file it cannot read' do
    skip 'root ignores file modes' if Process.uid.zero?
    files = base_files.merge('packs/a/models/locked.rb' => "class Locked\nend\n")
    analysis = analyze_after(files) { |root| root.join('packs/a/models/locked.rb').chmod(0) }

    expect(analysis.errors).to match([%r{\Apacks/a/models/locked\.rb: cannot read}])
  end

  it 'tolerates invalid UTF-8 in a Ruby comment' do
    expect(boundary_errors(base_files.merge('packs/a/models/bad.rb' => "# \xFF\nclass Bad\nend\n".b))).to eq([])
  end

  it 'rejects a regular file inside a symlinked directory escaping the repository root' do
    Dir.mktmpdir do |outside|
      Pathname(outside).join('evil.rb').write("class Evil\nend\n")
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/linked/*.rb'])
      analysis = analyze_after(base_files, config:) { |root| root.join('packs/a/linked').make_symlink(outside) }

      expect(analysis.errors).to eq(['packs/a/linked/evil.rb: resolves outside the repository root'])
    end
  end

  it 'reports a non-regular file such as a FIFO as not readable' do
    analysis = analyze_after(base_files) { |root| File.mkfifo(root.join('packs/a/models/pipe.rb').to_s) }

    expect(analysis.errors).to eq(['packs/a/models/pipe.rb: is not a readable file'])
  end

  it 'cleans brace-expanded relative dot matches from source patterns' do
    files = base_files.merge('boot.rb' => "class Boot\nend\n")
    config = sources_config(['{app,packs}/**/*.rb', '{.,packs/a}/*.rb'])

    expect(analyze_boundaries(files, config:).files).to include('boot.rb')
  end
end
