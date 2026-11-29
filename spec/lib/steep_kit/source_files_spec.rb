RSpec.describe SteepKit::SourceFiles do
  def with_root(files)
    with_fixture(files) { |root| yield described_class.new(root:), root }
  end

  describe '#expand' do
    it 'expands directories and files into sorted unique repo-relative paths' do
      with_root('app/b.rb' => '', 'app/a.rb' => '', 'lib/util/date.rb' => '') do |source_files|
        expect(source_files.expand(['app', 'lib/util/date.rb', 'app'])).to eq(
          ['app/a.rb', 'app/b.rb', 'lib/util/date.rb']
        )
      end
    end

    it 'rejects escaping, missing, and non-Ruby paths' do
      with_root('app/a.txt' => '') do |source_files|
        expect { source_files.expand(['../outside']) }.to raise_error(SteepKit::Error, /outside the repository root/)
        expect { source_files.expand(['nope']) }.to raise_error(SteepKit::Error, /does not exist/)
        expect { source_files.expand(['app/a.txt']) }.to raise_error(SteepKit::Error, /not a Ruby file/)
      end
    end

    it 'allows in-repo symlinks and rejects symlinks escaping the repository' do
      Dir.mktmpdir do |outside|
        FileUtils.touch(File.join(outside, 'outside.rb'))
        with_root('app/a.rb' => '', 'lib/shared.rb' => '') do |source_files, root|
          File.symlink(root.join('lib/shared.rb'), root.join('app/in_repo.rb'))
          expect(source_files.expand(['app'])).to eq(['app/a.rb', 'app/in_repo.rb'])

          File.symlink(File.join(outside, 'outside.rb'), root.join('app/escape.rb'))
          expect { source_files.expand(['app/escape.rb']) }.to raise_error(SteepKit::Error, /resolves outside the repository root/)
        end
      end
    end
  end

  describe '#analyses' do
    it 'returns one SourceAnalysis per expanded file' do
      with_root('app/a.rb' => "module A\nend\n") do |source_files|
        analyses = source_files.analyses(['app'])

        expect(analyses.map(&:path)).to eq(['app/a.rb'])
        expect(analyses.first).to be_a(SteepKit::SourceAnalysis)
      end
    end
  end
end
