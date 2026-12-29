RSpec.describe SteepKit::Boundaries::Manifests do
  def packages_config(patterns)
    "signature_paths: [app]\nboundaries:\n  packages: #{patterns.inspect}\n  sources: ['{app,packs}/**/*.rb']\n"
  end

  describe 'discovery' do
    it 'reads a package once when patterns overlap' do
      files = base_files.merge('packs/a/package.yml' => "dependencies: 5\n")

      expect(boundary_errors(files, config: packages_config(%w[packs/* packs/a]))).to eq(['packs/a/package.yml: dependencies must be an array'])
    end

    it 'reads packages in sorted order whatever the pattern order' do
      files = base_files.merge('packs/a/package.yml' => "dependencies: 5\n", 'packs/b/package.yml' => "dependencies: 5\n")

      expect(boundary_errors(files, config: packages_config(%w[packs/b packs/a]))).to eq(
        ['packs/a/package.yml: dependencies must be an array', 'packs/b/package.yml: dependencies must be an array']
      )
    end

    it 'ignores files that match a package pattern' do
      expect(boundary_errors(base_files.merge('packs/README.md' => "hi\n"))).to eq([])
    end

    it 'rejects a glob matching the repository root as a package' do
      expect(boundary_errors(base_files, config: packages_config(['{.,packs/*}']))).to include(match(/matches the repository root/))
    end

    it 'rejects a package directory or manifest resolving outside the repository root' do
      Dir.mktmpdir do |outside|
        Pathname(outside).join('package.yml').write("dependencies: []\n")
        analysis = analyze_after(base_files) do |root|
          root.join('packs/escape').make_symlink(outside)
          root.join('packs/a/package.yml').tap(&:delete).make_symlink(Pathname(outside).join('package.yml'))
        end

        expect(analysis.errors).to include('boundaries.packages packs/escape resolves outside the repository root', 'packs/a/package.yml: resolves outside the repository root')
      end
    end
  end

  describe 'reading' do
    it 'reports an unreadable manifest instead of crashing' do
      skip 'root ignores file modes' if Process.uid.zero?
      analysis = analyze_after(base_files) { |root| root.join('packs/a/package.yml').chmod(0) }

      expect(analysis.errors).to match([%r{\Apacks/a/package\.yml: cannot be read}])
    end

    it 'reports an unreadable package directory instead of crashing' do
      allow(SteepKit::Paths).to receive(:within?).and_wrap_original do |original, path, root|
        raise Errno::EACCES, 'denied' if path.to_s.end_with?('/packs/a')

        original.call(path, root)
      end

      expect(boundary_errors(base_files)).to include(match(%r{\Aboundaries\.packages packs/a cannot be read:}))
    end

    it 'reports a missing dependency once even when listed twice' do
      files = base_files.merge('packs/a/package.yml' => manifest(%w[packs/ghost packs/ghost]))

      expect(boundary_errors(files)).to eq(
        [
          'packs/a/package.yml: dependencies lists packs/ghost more than once',
          'packs/a/package.yml: dependency packs/ghost is not a discovered package'
        ]
      )
    end

    it 'reports a package.yml that is a directory as missing' do
      files = base_files.merge('packs/c/package.yml/keep' => 'x', 'packs/c/models/c_base.rb' => "class CBase\nend\n")

      expect(boundary_errors(files)).to eq(['packs/c/package.yml: package.yml is missing'])
    end

    it 'reports YAML aliases as invalid YAML' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: &x []\nvisible_to: *x\n")

      expect(boundary_errors(files)).to match([%r{\Apacks/b/package\.yml: invalid YAML}])
    end

    it 'does not put the absolute path of the file into a YAML syntax error' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: [\n")

      expect(boundary_errors(files)).to match([%r{\Apacks/b/package\.yml: invalid YAML: [^/]*\z}])
    end

    it 'reports a repeated top-level key at the line of its second occurrence' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: []\nvisible_to: [packs/a]\ndependencies: []\n")

      expect(boundary_errors(files)).to eq(['packs/b/package.yml:3: duplicate key dependencies'])
    end

    it 'reports every further occurrence of a repeated key' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: []\n'dependencies': []\n\"dependencies\": []\n")

      expect(boundary_errors(files)).to eq(['packs/b/package.yml:2: duplicate key dependencies', 'packs/b/package.yml:3: duplicate key dependencies'])
    end

    it 'does not treat a repeated merge key as a duplicate' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: []\n<<: {}\n<<: {}\n")

      expect(boundary_errors(files)).to eq([])
    end

    it 'reads a complex key without crashing and without calling it a duplicate' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: []\n? [x]\n: 1\n? [x]\n: 2\n")

      expect(boundary_errors(files)).to eq(['packs/b/package.yml: unknown keys: x (only dependencies and visible_to are supported)'])
    end

    it 'does not report a repeated key below the top level' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: []\nvisible_to: {x: 1, x: 2}\n")

      expect(boundary_errors(files)).to eq(['packs/b/package.yml: visible_to must be an array'])
    end

    it 'names the supported keys when it meets others' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: []\nenforce_privacy: true\npublic_path: app/public\n")

      expect(boundary_errors(files)).to eq(['packs/b/package.yml: unknown keys: enforce_privacy, public_path (only dependencies and visible_to are supported)'])
    end
  end

  describe 'a malformed visible_to' do
    it 'reports only itself when it is null' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: []\nvisible_to:\n")

      expect(boundary_errors(files)).to eq(['packs/b/package.yml: visible_to must be an array'])
    end

    it 'reports only itself when an entry is not a string' do
      files = base_files.merge('packs/b/package.yml' => "dependencies: []\nvisible_to: [5]\n")

      expect(boundary_errors(files)).to eq(['packs/b/package.yml: visible_to entries must be non-empty strings'])
    end
  end

  describe 'cycles' do
    it 'lists cycles sorted' do
      files = package_set('a' => %w[b], 'b' => %w[a c], 'c' => %w[d], 'd' => %w[c])

      expect(boundary_errors(files)).to eq(['dependency cycle: packs/a -> packs/b -> packs/a', 'dependency cycle: packs/c -> packs/d -> packs/c'])
    end

    it 'finds a cycle behind a branch without a back edge' do
      files = package_set('a' => %w[b], 'b' => %w[c d], 'c' => %w[a], 'd' => [])

      expect(boundary_errors(files)).to eq(['dependency cycle: packs/a -> packs/b -> packs/c -> packs/a'])
    end

    it 'does not report a diamond' do
      expect(boundary_errors(package_set('a' => %w[b c], 'b' => [], 'c' => %w[b]))).to eq([])
    end

    it 'reports a three-package cycle with a chord as one cycle' do
      expect(boundary_errors(package_set('a' => %w[b], 'b' => %w[c], 'c' => %w[a b]))).to eq(['dependency cycle: packs/a -> packs/b -> packs/c -> packs/a'])
    end

    it 'follows dependencies in sorted order' do
      expect(boundary_errors(package_set('a' => %w[c b], 'b' => %w[a], 'c' => %w[a]))).to eq(['dependency cycle: packs/a -> packs/b -> packs/a'])
    end

    it 'reports the shortest cycle' do
      expect(boundary_errors(package_set('a' => %w[b c], 'b' => %w[a], 'c' => %w[d], 'd' => %w[a]))).to eq(['dependency cycle: packs/a -> packs/b -> packs/a'])
    end

    it 'ignores non-component branches and inner back edges when finding a cycle path' do
      files = package_set('a' => %w[b c e], 'b' => %w[c], 'c' => %w[d], 'd' => %w[a], 'e' => %w[f], 'f' => [])

      expect(boundary_errors(files)).to eq(['dependency cycle: packs/a -> packs/c -> packs/d -> packs/a'])
    end
  end
end
