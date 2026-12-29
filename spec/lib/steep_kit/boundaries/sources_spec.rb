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

    it 'still reports a non-Ruby file with an extension and no foreign shebang' do
      files = base_files.merge('packs/a/bin/tool.sh' => "if [ -f x ]; then\n  echo hi\nfi\n")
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
      expect(analyze_boundaries(command("#!/usr/bin/sh \xFF\n".b), config:).files).not_to include('packs/a/bin/tool')
    end

    it 'treats a dotfile as extensionless and a name ending in a dot as having an extension' do
      files = base_files.merge('packs/a/bin/.tool' => "#!/bin/sh\n", 'packs/a/bin/tool.' => "Secret.run\n")
      config = sources_config(['{app,packs}/**/*.rb', 'packs/a/bin/.tool', 'packs/a/bin/tool.'])
      analysis = analyze_boundaries(files, config:)

      expect(analysis.left_out).to eq(['packs/a/bin/.tool'])
      expect(analysis.errors).to eq(["boundaries.sources matched 1 file with extension ., which is not read as Ruby (packs/a/bin/tool.): #{not_ruby_advice}"])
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

  describe 'file kinds' do
    def kinds_config(extra = '', patterns: ['{app,packs}/**/*.rb', '{bin,script}/**/*'])
      "signature_paths: [app]\nboundaries:\n  packages: [packs/*]\n  sources: #{patterns.inspect}\n#{extra}"
    end

    def extension_error(count, extension, examples)
      "boundaries.sources matched #{count} with extension #{extension}, which is not read as Ruby (#{examples}): #{not_ruby_advice}"
    end

    def secret_violation(path, line: 1)
      "#{path}:#{line}: Secret is private to packs/b (packs/b/models/secret.rb)"
    end

    describe 'extensions that are not Ruby' do
      it 'reports one file with an extension the engine does not read' do
        files = base_files.merge('script/seed.sql' => "select 1;\n")

        expect(boundary_errors(files, config: kinds_config)).to eq([extension_error('1 file', '.sql', 'script/seed.sql')])
      end

      it 'reports one error per extension, sorted by extension' do
        files = base_files.merge('bin/tool.sh' => "echo hi\n", 'script/data.yml' => "a: 1\n", 'script/README.md' => "# Notes\n")

        expect(boundary_errors(files, config: kinds_config)).to eq(
          [
            extension_error('1 file', '.md', 'script/README.md'),
            extension_error('1 file', '.sh', 'bin/tool.sh'),
            extension_error('1 file', '.yml', 'script/data.yml')
          ]
        )
      end

      it 'counts the files of an extension and lists three of them' do
        files = base_files.merge((1..5).to_h { |number| ["script/#{number}.md", "text\n"] })

        expect(boundary_errors(files, config: kinds_config)).to eq([extension_error('5 files', '.md', 'script/1.md, script/2.md, script/3.md, ...')])
      end

      it 'lists three files without an ellipsis' do
        files = base_files.merge((1..3).to_h { |number| ["script/#{number}.md", "text\n"] })

        expect(boundary_errors(files, config: kinds_config)).to eq([extension_error('3 files', '.md', 'script/1.md, script/2.md, script/3.md')])
      end

      it 'reports a template language it cannot read and finds no reference in it' do
        files = base_files.merge('app/x.html.haml' => "= Secret.run\n")
        analysis = analyze_boundaries(files, config: kinds_config(patterns: ['{app,packs}/**/*.rb', 'app/**/*']))

        expect(analysis.errors).to eq([extension_error('1 file', '.haml', 'app/x.html.haml')])
        expect(analysis.violations).to be_empty
      end

      it 'lets exclude accept a template language' do
        files = base_files.merge('app/x.html.haml' => "= Secret.run\n")
        config = kinds_config("  exclude: ['**/*.haml']\n", patterns: ['{app,packs}/**/*.rb', 'app/**/*'])

        expect(boundary_errors(files, config:)).to eq([])
      end

      it 'lets exclude accept a script' do
        files = base_files.merge('script/x.sh' => "echo hi\n")

        expect(boundary_errors(files, config: kinds_config("  exclude: ['script/*.sh']\n"))).to eq([])
      end

      it 'reads the built-in Ruby extensions as Ruby' do
        names = %w[x.rake config.ru a.gemspec b.jbuilder c.rabl d.thor e.builder]
        files = base_files.merge(names.to_h { |name| ["script/#{name}", "Secret\n"] })

        expect(boundary_violations(files, config: kinds_config)).to eq(names.sort.map { |name| secret_violation("script/#{name}") })
      end

      it 'reports an extension that only the application knows' do
        files = base_files.merge('lib/x.axlsx' => "Secret\n")
        config = kinds_config(patterns: ['{app,packs}/**/*.rb', 'lib/**/*'])

        expect(boundary_errors(files, config:)).to eq([extension_error('1 file', '.axlsx', 'lib/x.axlsx')])
      end

      it 'reads an extension listed in ruby_extensions as Ruby' do
        files = base_files.merge('lib/x.axlsx' => "Secret\n")
        config = kinds_config("  ruby_extensions: [axlsx]\n", patterns: ['{app,packs}/**/*.rb', 'lib/**/*'])

        expect(boundary_violations(files, config:)).to eq([secret_violation('lib/x.axlsx')])
      end

      it 'compares extensions case-sensitively' do
        files = base_files.merge('script/Y.RB' => "Secret\n", 'script/z.ERB' => "<%= Secret %>\n")

        expect(boundary_errors(files, config: kinds_config)).to eq(
          [extension_error('1 file', '.ERB', 'script/z.ERB'), extension_error('1 file', '.RB', 'script/Y.RB')]
        )
      end

      it 'reports a lock file' do
        files = base_files.merge('Gemfile.lock' => "GEM\n")
        config = kinds_config(patterns: ['{app,packs}/**/*.rb', 'Gemfile.lock'])

        expect(boundary_errors(files, config:)).to eq([extension_error('1 file', '.lock', 'Gemfile.lock')])
      end

      it 'reports a name ending in a dot as the extension "."' do
        files = base_files.merge('bin/t.' => "Secret\n")

        expect(boundary_errors(files, config: kinds_config)).to eq([extension_error('1 file', '.', 'bin/t.')])
      end

      it 'reports the extension of a pattern whose only match has one, not a missing match' do
        files = base_files.merge('only/a.sh' => "echo hi\n")
        config = kinds_config(patterns: ['{app,packs}/**/*.rb', 'only/*'])

        expect(boundary_errors(files, config:)).to eq([extension_error('1 file', '.sh', 'only/a.sh')])
      end

      it 'drops a link to a matched file before classifying it' do
        files = base_files.merge('script/x.rb' => "Secret\n")
        analysis = analyze_after(files, config: kinds_config) { |root| root.join('bin').tap(&:mkpath).join('x.sh').make_symlink('../script/x.rb') }

        expect(analysis.errors).to eq([])
        expect(analysis.files).to include('script/x.rb')
        expect(analysis.files).not_to include('bin/x.sh')
      end

      it 'scans a link and its target once, as the target' do
        files = base_files.merge('script/real' => "#!/usr/bin/env ruby\nSecret\n")
        analysis = analyze_after(files, config: kinds_config) { |root| root.join('bin').tap(&:mkpath).join('link').make_symlink('../script/real') }

        expect(analysis.files.grep(%r{\A(bin|script)/})).to eq(['script/real'])
        expect(analysis.violations.map(&:message)).to eq([secret_violation('script/real', line: 2)])
      end
    end

    describe 'files that say twice that they are not Ruby' do
      it 'leaves out an extensioned file whose shebang names a foreign interpreter' do
        files = base_files.merge('bin/tool.sh' => "#!/bin/sh\necho hi\n", 'script/x.py' => "#!/usr/bin/env python3\nprint(1)\n")
        analysis = analyze_boundaries(files, config: kinds_config)

        expect(analysis.errors).to eq([])
        expect(analysis.left_out).to eq(%w[bin/tool.sh script/x.py])
        expect(analysis.files).not_to include('bin/tool.sh')
      end

      it 'reports an extensioned file whose shebang is not foreign' do
        files = base_files.merge('script/x.sh' => "#!/usr/bin/env ruby\nSecret\n")

        expect(boundary_errors(files, config: kinds_config)).to eq([extension_error('1 file', '.sh', 'script/x.sh')])
      end

      it 'reports a shell library without a shebang' do
        files = base_files.merge('script/lib.sh' => "log() { echo \"$1\"; }\n")

        expect(boundary_errors(files, config: kinds_config)).to eq([extension_error('1 file', '.sh', 'script/lib.sh')])
      end

      it 'lets a Ruby extension win over a foreign shebang' do
        files = base_files.merge('script/tool.rb' => "#!/bin/sh\nSecret\n")
        analysis = analyze_boundaries(files, config: kinds_config)

        expect(analysis.left_out).to eq([])
        expect(analysis.violations.map(&:message)).to eq([secret_violation('script/tool.rb', line: 2)])
      end

      it 'lets an ruby_extensions entry win over a foreign shebang' do
        files = base_files.merge('lib/x.axlsx' => "#!/bin/sh\nSecret\n")
        config = kinds_config("  ruby_extensions: [axlsx]\n", patterns: ['{app,packs}/**/*.rb', 'lib/**/*'])

        expect(analyze_boundaries(files, config:).left_out).to eq([])
      end
    end

    describe 'extensionless commands' do
      def command_violations(first_line)
        boundary_violations(base_files.merge('bin/cmd' => "#{first_line}\nSecret\n"), config: kinds_config)
      end

      it 'reads a rails runner command as Ruby' do
        expect(command_violations('#!/usr/bin/env rails runner')).to eq([secret_violation('bin/cmd', line: 2)])
      end

      [
        '#!/usr/bin/env rake', '#!/usr/bin/env rackup', '#!/usr/bin/env -S bundle exec rails runner', '#!/usr/bin/env dotenv',
        '#!/usr/bin/env FOO=1 ruby', '#!/usr/bin/env', '#!'
      ].each do |line|
        it "reads #{line} as Ruby" do
          expect(command_violations(line).size).to eq(1)
        end
      end

      ['#!/usr/bin/env python3.11', '#!/home/ruby/bin/python', '#!/usr/bin/env tsx', "#!/bin/sh\nexec ruby -x \"$0\""].each do |line|
        it "leaves out #{line.lines.first.strip}" do
          files = base_files.merge('bin/cmd' => "#{line}\nSecret\n")
          analysis = analyze_boundaries(files, config: kinds_config)

          expect(analysis.errors).to eq([])
          expect(analysis.left_out).to eq(['bin/cmd'])
          expect(analysis.violations).to be_empty
        end
      end

      it 'scans a file without a shebang' do
        expect(boundary_violations(base_files.merge('script/deploy' => "Secret\n"), config: kinds_config)).to eq([secret_violation('script/deploy')])
      end

      it 'scans an empty file, a file starting with a byte order mark, a Gemfile and a Rakefile' do
        files = base_files.merge('script/empty' => '', 'script/bom' => "\uFEFF#!/bin/sh\n", 'script/Gemfile' => "source 'x'\n", 'script/Rakefile' => "task :x\n")

        expect(analyze_boundaries(files, config: kinds_config).files).to include('script/empty', 'script/bom', 'script/Gemfile', 'script/Rakefile')
      end

      it 'reports prose as a syntax error and lets exclude accept it' do
        files = base_files.merge('script/Dockerfile' => "RUN echo \"unterminated\n")

        expect(boundary_errors(files, config: kinds_config).first).to start_with('script/Dockerfile:')
        expect(boundary_errors(files, config: kinds_config("  exclude: ['script/Dockerfile']\n"))).to eq([])
      end

      it 'names the shebang in a syntax error of an extensionless file read as Ruby' do
        files = base_files.merge('bin/odd' => "#!/usr/bin/env nu\nlet x = (\n")
        errors = boundary_errors(files, config: kinds_config)

        expect(errors).not_to be_empty
        hint = "(extensionless file with shebang '#!/usr/bin/env nu' is read as Ruby; add it to boundaries.exclude if it is not Ruby)"

        expect(errors).to all(match(%r{\Abin/odd:\d+: syntax error: .* #{Regexp.escape(hint)}\z}))
      end

      it 'adds no hint to a syntax error of a file without a shebang' do
        errors = boundary_errors(base_files.merge('bin/odd' => "let x = (\n"), config: kinds_config)

        expect(errors.join).not_to include('extensionless file')
      end

      it 'adds no hint to a syntax error of a file with an extension' do
        errors = boundary_errors(base_files.merge('script/odd.rb' => "#!/bin/sh\nlet x = (\n"), config: kinds_config)

        expect(errors).not_to be_empty
        expect(errors.join).not_to include('extensionless file')
      end
    end

    describe 'left-out files' do
      let(:shell_files) { base_files.merge('bin/a' => "#!/bin/sh\n", 'bin/b' => "#!/usr/bin/env bash\n") }

      it 'lists them sorted and apart from the scanned files' do
        analysis = analyze_boundaries(shell_files, config: kinds_config)

        expect(analysis.left_out).to eq(%w[bin/a bin/b])
        expect(analysis.left_out).to be_frozen
        expect(analysis.files).not_to include('bin/a', 'bin/b')
      end

      it 'prints their count in the success line' do
        _, stdout, = run_boundaries(shell_files, config: kinds_config)

        expect(stdout).to eq("lint-boundaries: 0 cross-package references respect the boundaries of 2 packages (2 files with a non-Ruby shebang left out)\n")
      end

      it 'prints the singular for one file' do
        _, stdout, = run_boundaries(base_files.merge('bin/a' => "#!/bin/sh\n"), config: kinds_config)

        expect(stdout).to end_with("(1 file with a non-Ruby shebang left out)\n")
      end

      it 'prints nothing about left-out files when there are none' do
        _, stdout, = run_boundaries(base_files.merge('script/ok.rb' => "class Ok\nend\n"), config: kinds_config)

        expect(stdout).to eq("lint-boundaries: 0 cross-package references respect the boundaries of 2 packages\n")
      end

      it 'prints nothing about them on a failing run' do
        files = shell_files.merge('script/x.sql' => "select 1;\n")
        status, stdout, stderr = run_boundaries(files, config: kinds_config)

        expect(status).to eq(1)
        expect(stdout).to be_empty
        expect(stderr).not_to include('left out')
      end

      it 'counts a pattern whose matches were all left out as matching' do
        files = base_files.merge('only/a' => "#!/bin/sh\n")
        config = kinds_config(patterns: ['{app,packs}/**/*.rb', 'only/*'])

        expect(boundary_errors(files, config:)).to eq([])
      end

      it 'reports a package whose files are all left out as having no scanned files' do
        files = base_files.merge('packs/c/package.yml' => manifest, 'packs/c/bin/run' => "#!/bin/sh\n")
        config = kinds_config(patterns: ['{app,packs}/**/*.rb', 'packs/c/bin/*'])

        expect(boundary_errors(files, config:)).to eq(['package packs/c has no scanned files; check boundaries.sources'])
      end
    end

    describe 'ruby_extensions' do
      def settings_for(value)
        SteepKit::Config.new(
          root: Pathname('.'),
          signature_paths: ['app'],
          boundaries: { packages: ['packs/*'], sources: ['app/**/*.rb'], ruby_extensions: value }
        ).boundaries
      end

      it 'defaults to no extra extension' do
        expect(settings_for([]).ruby_extensions).to eq([])
      end

      it 'keeps the listed extensions without duplicates' do
        expect(settings_for(%w[axlsx arb axlsx]).ruby_extensions).to eq(%w[axlsx arb])
      end

      it 'rejects an extension that is already read as Ruby' do
        expect { settings_for(['rb']) }.to raise_error(SteepKit::Error, 'boundaries.ruby_extensions entry rb is already read as Ruby')
      end

      it 'rejects erb' do
        expect { settings_for(['erb']) }.to raise_error(SteepKit::Error, 'boundaries.ruby_extensions entry erb is always read as ERB')
      end

      it 'rejects a dot, a non-string and a non-array' do
        expect { settings_for(['.cap']) }.to raise_error(SteepKit::Error, /boundaries.ruby_extensions entries must be extensions without a dot/)
        expect { settings_for([3]) }.to raise_error(SteepKit::Error, /boundaries.ruby_extensions entries must be extensions without a dot/)
        expect { settings_for({}) }.to raise_error(SteepKit::Error, 'boundaries.ruby_extensions must be an array')
      end
    end
  end
end
