require 'open3'

RSpec.describe SteepKit::WorkspaceGraph do
  let(:root) { Pathname(Dir.mktmpdir).realpath }

  after { FileUtils.remove_entry(root) if root.exist? }

  def write_files(*paths)
    paths.each do |path|
      root.join(path).dirname.mkpath
      root.join(path).write("module #{File.basename(path, '.*').capitalize}\nend\n")
    end
  end

  def git(directory, *args)
    output, status = Open3.capture2e(described_class::GIT_ENV, 'git', '-c', 'init.defaultBranch=main', *args, chdir: directory.to_s)
    raise "git #{args.join(' ')} failed: #{output}" unless status.success?
  end

  def indexed
    described_class.build(root).documents.map(&:uri).grep(%r{\Afile://}).map { |uri| uri.delete_prefix("file://#{root}/") }.sort
  end

  context 'when the root is a git work tree' do
    before do
      git(root, 'init', '-q')
      root.join('.gitignore').write(".worktrees/\n/notebooks/*\n")
      write_files('app/tracked.rb', 'lib/tasks/deleted.rake', 'config.ru')
      git(root, 'add', '.')
      root.join('lib/tasks/deleted.rake').delete
    end

    it 'indexes tracked and untracked files, excluding ignored paths, nested clones, and root vendor/tmp' do
      write_files('app/untracked.rb', '.worktrees/old/app/tracked.rb', 'notebooks/scratch.rb', 'tools/clone/lib/clone.rb')
      write_files('vendor/bundle/ruby/4.0.0/gems/gem-1.0/lib/gem.rb', 'tmp/cache/scratch.rb', 'app/vendor/kept.rb', 'vendor.rb')
      git(root.join('tools/clone'), 'init', '-q')

      expect(indexed).to eq(['app/tracked.rb', 'app/untracked.rb', 'app/vendor/kept.rb', 'config.ru', 'vendor.rb'])
    end

    it 'ignores exported GIT_DIR and git pathspec switches' do
      other = Pathname(Dir.mktmpdir)
      git(other, 'init', '-q')
      previous = ENV.values_at('GIT_DIR', 'GIT_WORK_TREE', 'GIT_GLOB_PATHSPECS')
      ENV['GIT_DIR'] = other.join('.git').to_s
      ENV['GIT_WORK_TREE'] = other.to_s
      ENV['GIT_GLOB_PATHSPECS'] = '1'

      expect(indexed).to eq(['app/tracked.rb', 'config.ru'])
    ensure
      ENV['GIT_DIR'], ENV['GIT_WORK_TREE'], ENV['GIT_GLOB_PATHSPECS'] = previous
      FileUtils.remove_entry(other)
    end
  end

  context 'when the root is not a git work tree' do
    it 'walks the root, pruning excluded root directories' do
      write_files('app/a.rb', '.worktrees/old/app/a.rb', 'vendor/bundle/gem.rb', 'lib/tasks/t.rake', 'README.md')

      expect(indexed).to eq(['.worktrees/old/app/a.rb', 'app/a.rb', 'lib/tasks/t.rake'])
    end
  end
end
