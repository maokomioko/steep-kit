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

  describe 'extensionless files' do
    let(:config) { sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/*']) }
    let(:body) { "Secret.run\n" }

    def command(first_line, text = body)
      base_files.merge('packs/a/bin/tool' => "#{first_line}#{text}")
    end

    ['#!/usr/bin/env ruby', '#!/usr/bin/ruby -w', '#! /usr/bin/env ruby', '#!/usr/bin/env -S ruby --yjit', '#!/usr/bin/env RUBY'].each do |shebang|
      it "scans a command with #{shebang}" do
        expect(boundary_violations(command("#{shebang}\n"), config:).size).to eq(1)
      end
    end

    ['#!/bin/sh', '#!/usr/bin/env bash', '#!/usr/bin/env node'].each do |shebang|
      it "leaves out a command with #{shebang}" do
        expect(analyze_boundaries(command("#{shebang}\n"), config:).files).not_to include('packs/a/bin/tool')
        expect(boundary_errors(command("#{shebang}\n"), config:)).to eq([])
      end
    end

    it 'scans a file without a shebang' do
      expect(boundary_violations(command(''), config:).size).to eq(1)
    end

    it 'scans an empty file' do
      expect(analyze_boundaries(base_files.merge('packs/a/bin/tool' => ''), config:).files).to include('packs/a/bin/tool')
    end

    it 'scans a file with a byte order mark before the shebang' do
      expect(boundary_violations(command("\uFEFF#!/bin/sh\n"), config:).size).to eq(1)
    end

    it 'does not report a missing match when a pattern matches only left-out files' do
      files = base_files.merge('packs/a/bin/tool' => "#!/bin/sh\necho hi\n")
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/*'])

      expect(boundary_errors(files, config:)).to eq([])
    end

    it 'excludes a command before classifying it' do
      excluding = "#{config}  exclude:\n    - packs/a/bin/tool\n"

      expect(analyze_boundaries(command("#!/usr/bin/env ruby\n"), config: excluding).files).not_to include('packs/a/bin/tool')
    end

    it 'keeps scanning a .rb file with a shell shebang' do
      files = base_files.merge('packs/a/models/tool.rb' => "#!/bin/sh\nSecret.run\n")

      expect(boundary_violations(files).size).to eq(1)
    end

    it 'still reports a non-Ruby file with an extension' do
      files = base_files.merge('packs/a/bin/tool.sh' => "#!/bin/sh\nif [ -f x ]; then\n  echo hi\nfi\n")
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/*.sh'])

      expect(boundary_errors(files, config:).join).to include('packs/a/bin/tool.sh')
    end

    it 'scans an extensionless file whose first line is a plain comment' do
      expect(boundary_violations(command("# frozen_string_literal: true\n"), config:).size).to eq(1)
    end

    it 'scans a file whose shebang is preceded by whitespace' do
      expect(boundary_violations(command(" #!/bin/sh\n"), config:).size).to eq(1)
    end

    it 'scans a shebang with CRLF or no trailing newline' do
      expect(boundary_violations(command("#!/usr/bin/env ruby\r\n"), config:).size).to eq(1)
      expect(analyze_boundaries(command("#!/bin/sh\r\n"), config:).files).not_to include('packs/a/bin/tool')
      expect(analyze_boundaries(base_files.merge('packs/a/bin/tool' => '#!/bin/sh'), config:).files).not_to include('packs/a/bin/tool')
      expect(analyze_boundaries(base_files.merge('packs/a/bin/tool' => '#!/usr/bin/env ruby'), config:).files).to include('packs/a/bin/tool')
    end

    it 'scans a shebang naming jruby or ruby3.4' do
      expect(analyze_boundaries(command("#!/usr/bin/env jruby\n"), config:).files).to include('packs/a/bin/tool')
      expect(analyze_boundaries(command("#!/usr/bin/ruby3.4\n"), config:).files).to include('packs/a/bin/tool')
    end

    it 'scans a shebang line whose bytes are not valid UTF-8' do
      expect(analyze_boundaries(command("#!/usr/bin/\xFF ruby\n".b), config:).files).to include('packs/a/bin/tool')
      expect(analyze_boundaries(command("#!/usr/bin/\xFF sh\n".b), config:).files).not_to include('packs/a/bin/tool')
    end

    it 'treats a dotfile as extensionless and a name ending in a dot as having an extension' do
      files = base_files.merge('packs/a/bin/.tool' => "#!/bin/sh\n", 'packs/a/bin/tool.' => "#!/bin/sh\nSecret.run\n")
      found = analyze_boundaries(files, config:).files

      expect(found).not_to include('packs/a/bin/.tool')
      expect(found).to include('packs/a/bin/tool.')
    end

    it 'goes through the ERB skeleton for an .erb file with a shell shebang' do
      files = base_files.merge('packs/a/bin/tool.erb' => "#!/bin/sh\n<%= Secret.run %>\n")
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/*.erb'])

      expect(boundary_violations(files, config:).size).to eq(1)
    end

    it 'reports an extensionless file it cannot read' do
      skip 'root ignores file modes' if Process.uid.zero?
      analysis = analyze_after(command("#!/usr/bin/env ruby\n"), config:) { |root| root.join('packs/a/bin/tool').chmod(0) }

      expect(analysis.errors).to match([%r{\Apacks/a/bin/tool: cannot be read}])
    end
  end

  describe 'extensionless commands through the analysis' do
    let(:config) { sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/*']) }

    it 'reports a private constant named by a Ruby command in the CLI output' do
      status, _stdout, stderr = run_boundaries(base_files.merge('packs/a/bin/tool' => "#!/usr/bin/env ruby\nSecret.run\n"), config:)

      expect(status).to eq(1)
      expect(stderr).to include('packs/a/bin/tool:2: Secret is private to packs/b')
    end

    it 'exits 0 for the same text under a shell shebang' do
      status, _stdout, stderr = run_boundaries(base_files.merge('packs/a/bin/tool' => "#!/bin/sh\nSecret.run\n"), config:)

      expect(status).to eq(0)
      expect(stderr).to be_empty
    end
  end

  describe 'symlinks to matched files' do
    let(:config) { sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/*']) }
    let(:files) { base_files.merge('packs/a/bin/tool' => "#!/usr/bin/env ruby\nSecret.run\n") }

    it 'scans a file once under its real path' do
      analysis = analyze_after(files, config:) { |root| root.join('packs/a/bin/alias').make_symlink('tool') }

      expect(analysis.files.grep(%r{packs/a/bin})).to eq(['packs/a/bin/tool'])
      expect(analysis.violations.size).to eq(1)
    end

    it 'scans a symlink whose target is not matched under the symlink path' do
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/alias'])
      analysis = analyze_after(files, config:) { |root| root.join('packs/a/bin/alias').make_symlink('tool') }

      expect(analysis.files.grep(%r{packs/a/bin})).to eq(['packs/a/bin/alias'])
    end

    it 'scans a symlink once when its target is excluded' do
      extra = "  exclude:\n    - packs/a/bin/tool\n"
      analysis = analyze_after(files, config: "#{config}#{extra}") { |root| root.join('packs/a/bin/alias').make_symlink('tool') }

      expect(analysis.files.grep(%r{packs/a/bin})).to eq(['packs/a/bin/alias'])
    end

    it 'leaves out a link to a foreign script together with its target' do
      shell = base_files.merge('packs/a/bin/tool' => "#!/bin/sh\nSecret.run\n")
      analysis = analyze_after(shell, config:) { |root| root.join('packs/a/bin/alias').make_symlink('tool') }

      expect(analysis.errors).to eq([])
      expect(analysis.files.grep(%r{packs/a/bin})).to eq([])
    end

    it 'scans a chain of links once under the real path' do
      analysis = analyze_after(files, config:) do |root|
        root.join('packs/a/bin/v').make_symlink('tool')
        root.join('packs/a/bin/u').make_symlink('v')
      end

      expect(analysis.files.grep(%r{packs/a/bin})).to eq(['packs/a/bin/tool'])
    end

    it 'scans a file reached through a symlinked directory once under the real path' do
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/*', 'packs/a/bin2/*'])
      analysis = analyze_after(files, config:) { |root| root.join('packs/a/bin2').make_symlink('bin') }

      expect(analysis.files.grep(%r{packs/a/bin})).to eq(['packs/a/bin/tool'])
      expect(analysis.violations.size).to eq(1)
    end

    it 'leaves out a link to an unmatched shell script' do
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/alias'])
      shell = base_files.merge('packs/a/bin/tool' => "#!/bin/sh\nSecret.run\n")
      analysis = analyze_after(shell, config:) { |root| root.join('packs/a/bin/alias').make_symlink('tool') }

      expect(analysis.errors).to eq([])
      expect(analysis.files.grep(%r{packs/a/bin})).to eq([])
    end

    it 'classifies an extensionless link to an unmatched .rb target by the target first line' do
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/alias'])
      target = base_files.merge('tools/tool.rb' => "#!/bin/sh\nSecret.run\n", 'packs/a/bin/keep.txt' => 'x')
      analysis = analyze_after(target, config:) { |root| root.join('packs/a/bin/alias').make_symlink('../../../tools/tool.rb') }

      expect(analysis.errors).to eq([])
      expect(analysis.files).not_to include('packs/a/bin/alias')
    end

    it 'scans two links to one unmatched target under each link path' do
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/l*'])
      analysis = analyze_after(files, config:) do |root|
        root.join('packs/a/bin/l1').make_symlink('tool')
        root.join('packs/a/bin/l2').make_symlink('tool')
      end

      expect(analysis.files.grep(%r{packs/a/bin})).to eq(%w[packs/a/bin/l1 packs/a/bin/l2])
    end

    it 'keeps the error for a broken symlink' do
      analysis = analyze_after(files, config:) { |root| root.join('packs/a/bin/dead').make_symlink('missing') }

      expect(analysis.errors).to eq(['packs/a/bin/dead: is not a readable file'])
    end
  end
end
