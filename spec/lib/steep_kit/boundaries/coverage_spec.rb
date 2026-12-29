RSpec.describe SteepKit::Boundaries::Coverage do
  def coverage_config(extra = '', sources: ['app/**/*.rb', 'packs/*/{models,public}/**/*.rb'])
    "signature_paths: [app]\nboundaries:\n  packages: [packs/*]\n  sources: #{sources.inspect}\n#{extra}"
  end

  def uncovered(directory, count, examples)
    noun = count == 1 ? '1 file is' : "#{count} files are"
    "#{directory}: #{noun} matched by neither boundaries.sources nor boundaries.exclude (#{examples}): widen boundaries.sources or extend boundaries.exclude"
  end

  def linked(path)
    "#{path}: a symlinked directory is not followed (list it in a boundaries.sources pattern or add it to boundaries.exclude)"
  end

  def with_files(extra)
    base_files.merge(extra)
  end

  describe 'a Ruby or template file under a package' do
    it 'reports a file that no pattern matches and exclude does not remove' do
      files = with_files('packs/a/spec/a_spec.rb' => "class ASpec\nend\n")

      expect(boundary_errors(files, config: coverage_config)).to eq([uncovered('packs/a', 1, 'packs/a/spec/a_spec.rb')])
    end

    it 'sorts the examples as strings, a file before the directory of the same name' do
      files = with_files(%w[m/z m m/a n].to_h { |name| ["packs/b/#{name}.rb", "class X#{name.tr('/', '_')}\nend\n"] })

      expect(boundary_errors(files, config: coverage_config)).to eq([uncovered('packs/b', 4, 'packs/b/m.rb, packs/b/m/a.rb, packs/b/m/z.rb, ...')])
    end

    it 'counts the files and lists three sorted examples' do
      files = with_files((1..12).to_h { |number| [format('packs/b/spec/%02d_spec.rb', number), "class S#{number}\nend\n"] })

      expect(boundary_errors(files, config: coverage_config)).to eq(
        [uncovered('packs/b', 12, 'packs/b/spec/01_spec.rb, packs/b/spec/02_spec.rb, packs/b/spec/03_spec.rb, ...')]
      )
    end

    it 'lists three files without an ellipsis' do
      files = with_files((1..3).to_h { |number| ["packs/b/spec/#{number}_spec.rb", "class S#{number}\nend\n"] })

      expect(boundary_errors(files, config: coverage_config)).to eq([uncovered('packs/b', 3, 'packs/b/spec/1_spec.rb, packs/b/spec/2_spec.rb, packs/b/spec/3_spec.rb')])
    end

    it 'accepts a file that exclude removes' do
      files = with_files('packs/a/spec/a_spec.rb' => "class ASpec\nend\n")

      expect(boundary_errors(files, config: coverage_config("  exclude: ['packs/*/spec/**']\n"))).to eq([])
    end

    it 'accepts a file that is left out because of its shebang' do
      files = with_files('packs/a/bin/run.sh' => "#!/bin/sh\n")
      config = coverage_config(sources: ['app/**/*.rb', 'packs/*/{models,public}/**/*.rb', 'packs/a/bin/*.sh'])

      expect(boundary_errors(files, config:)).to eq([])
    end

    it 'reports ERB, Haml, Slim, rake and other Ruby extensions' do
      names = %w[x.erb y.html.haml z.slim t.rake u.ru v.gemspec]
      files = with_files(names.to_h { |name| ["packs/a/extra/#{name}", "x\n"] })

      expect(boundary_errors(files, config: coverage_config)).to eq(
        [uncovered('packs/a', 6, 'packs/a/extra/t.rake, packs/a/extra/u.ru, packs/a/extra/v.gemspec, ...')]
      )
    end

    it 'reports an extension listed in ruby_extensions' do
      files = with_files('packs/a/views/x.axlsx' => "x\n", 'packs/a/views/y.cap' => "x\n")

      expect(boundary_errors(files, config: coverage_config("  ruby_extensions: [axlsx]\n"))).to eq([uncovered('packs/a', 1, 'packs/a/views/x.axlsx')])
    end

    it 'ignores extensionless files and other extensions' do
      files = with_files('packs/a/Rakefile' => "task :x\n", 'packs/a/bin/setup' => "#!/bin/sh\n", 'packs/a/notes.md' => "# Notes\n", 'packs/a/data.yml' => "a: 1\n")

      expect(boundary_errors(files, config: coverage_config)).to eq([])
    end

    it 'walks a dot directory like any other' do
      files = with_files('packs/a/.hid/h.rb' => "class H\nend\n")

      expect(boundary_errors(files, config: coverage_config)).to eq([uncovered('packs/a', 1, 'packs/a/.hid/h.rb')])
    end

    it 'counts a file below a nested package for the nested package only' do
      files = with_files('packs/a/inner/package.yml' => manifest, 'packs/a/inner/models/m.rb' => "class M\nend\n", 'packs/a/inner/spec/s.rb' => "class S\nend\n")
      config = coverage_config(sources: ['app/**/*.rb', 'packs/*/{models,public}/**/*.rb', 'packs/*/inner/models/*.rb']).sub('[packs/*]', '[packs/*, packs/*/inner]')

      expect(boundary_errors(files, config:)).to eq([uncovered('packs/a/inner', 1, 'packs/a/inner/spec/s.rb')])
    end

    it 'sorts the errors by directory' do
      files = with_files('packs/b/spec/s.rb' => "x\n", 'packs/a/spec/s.rb' => "x\n", 'app/spec/s.rb' => "x\n")
      config = coverage_config(sources: ['app/models/*.rb', 'packs/*/{models,public}/**/*.rb'])

      expect(boundary_errors(files, config:)).to eq(
        [uncovered('app', 1, 'app/spec/s.rb'), uncovered('packs/a', 1, 'packs/a/spec/s.rb'), uncovered('packs/b', 1, 'packs/b/spec/s.rb')]
      )
    end

    it 'keeps the error for a package without a scanned file' do
      files = base_files.merge('packs/c/package.yml' => manifest)

      expect(boundary_errors(files, config: coverage_config)).to eq(['package packs/c has no scanned files; check boundaries.sources'])
    end

    it 'reads a package that is a symlinked directory' do
      files = with_files('shared/c/package.yml' => manifest, 'shared/c/models/c.rb' => "class C\nend\n", 'shared/c/spec/s.rb' => "class S\nend\n")
      config = coverage_config(sources: ['app/**/*.rb', 'packs/*/{models,public}/**/*.rb'])
      analysis = analyze_after(files, config:) { |root| root.join('packs/c').make_symlink('../shared/c') }

      expect(analysis.errors).to eq([uncovered('packs/c', 1, 'packs/c/spec/s.rb')])
    end
  end

  describe 'a Ruby or template file under a host directory' do
    it 'reports a file that no pattern matches' do
      files = with_files('app/spec/s_spec.rb' => "x\n", 'app/views/v.html.erb' => "x\n")
      config = coverage_config(sources: ['app/models/**/*.rb', 'packs/*/{models,public}/**/*.rb'])

      expect(boundary_errors(files, config:)).to eq([uncovered('app', 2, 'app/spec/s_spec.rb, app/views/v.html.erb')])
    end

    it 'walks a default host directory that exists and skips one that does not' do
      files = with_files('lib/x.rb' => "x\n")

      expect(boundary_errors(files, config: coverage_config)).to eq([uncovered('lib', 1, 'lib/x.rb')])
      expect(boundary_errors(base_files, config: coverage_config)).to eq([])
    end

    it 'does not walk a directory that is not a host directory' do
      expect(boundary_errors(with_files('config/x.rb' => "x\n"), config: coverage_config)).to eq([])
    end

    it 'does not walk anything when host is empty' do
      expect(boundary_errors(with_files('app/spec/s.rb' => "x\n"), config: coverage_config("  host: []\n", sources: ['packs/*/{models,public}/**/*.rb']))).to eq([])
    end
  end

  describe 'a symlinked directory under a package' do
    let(:files) { with_files('packs/b/shared_models/s.rb' => "class Shared\nend\n") }

    it 'is reported when nothing reads through it' do
      analysis = analyze_after(files, config: coverage_config) { |root| root.join('packs/a/models/shared').make_symlink('../../b/shared_models') }

      expect(analysis.errors).to eq([linked('packs/a/models/shared'), uncovered('packs/b', 1, 'packs/b/shared_models/s.rb')])
    end

    it 'is accepted when exclude matches it' do
      config = coverage_config("  exclude: ['packs/a/models/shared', 'packs/b/shared_models/**']\n")
      analysis = analyze_after(files, config:) { |root| root.join('packs/a/models/shared').make_symlink('../../b/shared_models') }

      expect(analysis.errors).to eq([])
    end

    it 'is accepted when exclude matches everything below it' do
      ['packs/a/models/shared/**', 'packs/*/models/shared/**'].each do |pattern|
        config = coverage_config("  exclude: [#{pattern.inspect}, 'packs/b/shared_models/**']\n")
        analysis = analyze_after(files, config:) { |root| root.join('packs/a/models/shared').make_symlink('../../b/shared_models') }

        expect(analysis.errors).to eq([])
      end
    end

    it 'is accepted when exclude removes a spec tree reached through a link' do
      extra = files.merge('shared/s_spec.rb' => "class SSpec\nend\n")
      config = coverage_config("  exclude: ['packs/*/spec/**', 'shared/**', 'packs/b/shared_models/**']\n")
      analysis = analyze_after(extra, config:) { |root| root.join('packs/a/spec').make_symlink('../../shared') }

      expect(analysis.errors).to eq([])
    end

    it 'is accepted when an explicit pattern reads a file through it' do
      config = coverage_config(sources: ['app/**/*.rb', 'packs/*/{models,public}/**/*.rb', 'packs/a/models/shared/*.rb', 'packs/b/shared_models/*.rb'])
      analysis = analyze_after(files, config:) { |root| root.join('packs/a/models/shared').make_symlink('../../b/shared_models') }

      expect(analysis.errors).to eq([])
    end

    it 'is reported once per link, sorted by path, with the file errors of its package first' do
      extra = files.merge('packs/a/spec/s.rb' => "x\n")
      analysis = analyze_after(extra, config: coverage_config) do |root|
        root.join('packs/a/models/z_link').make_symlink('../../b/shared_models')
        root.join('packs/a/models/a_link').make_symlink('../../b/shared_models')
      end

      expect(analysis.errors).to eq(
        [uncovered('packs/a', 1, 'packs/a/spec/s.rb'), linked('packs/a/models/a_link'), linked('packs/a/models/z_link'), uncovered('packs/b', 1, 'packs/b/shared_models/s.rb')]
      )
    end

    it 'is a file to report when it links a Ruby file that no pattern reaches, under either name' do
      extra = base_files.merge('shared/y.rb' => "class Y\nend\n")
      analysis = analyze_after(extra, config: coverage_config) { |root| root.join('packs/a/spec_link.rb').make_symlink('../../shared/y.rb') }

      expect(analysis.errors).to eq([uncovered('packs/a', 1, 'packs/a/spec_link.rb')])
    end

    it 'is accepted when exclude matches the link' do
      extra = base_files.merge('shared/y.rb' => "class Y\nend\n")
      config = coverage_config("  exclude: ['packs/a/spec_link.rb']\n")
      analysis = analyze_after(extra, config:) { |root| root.join('packs/a/spec_link.rb').make_symlink('../../shared/y.rb') }

      expect(analysis.errors).to eq([])
    end

    it 'is ignored when it dangles' do
      analysis = analyze_after(base_files, config: coverage_config) { |root| root.join('packs/a/spec_link.rb').make_symlink('nowhere.rb') }

      expect(analysis.errors).to eq([])
    end

    it 'is not a regular file even when it is named like Ruby' do
      analysis = analyze_after(base_files, config: coverage_config) { |root| root.join('packs/a/spec_link.rb').make_symlink('models/a_base.rb') }

      expect(analysis.errors).to eq([])
    end
  end
end
