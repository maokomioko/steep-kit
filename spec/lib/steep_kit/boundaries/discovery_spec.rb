RSpec.describe SteepKit::Boundaries::Discovery do
  def discover(files, label: 'boundaries.sources', exclude: [])
    with_fixture(files, "signature_paths: []\n") do |root|
      yield described_class.new(root:, label:, exclude:), root
    end
  end

  it 'returns the sorted regular files the patterns match, once each' do
    discover({ 'b/y.rb' => '', 'a/x.rb' => '', 'a/z.txt' => '' }) do |discovery|
      expect(discovery.files(['b/*.rb', 'a/*', 'a/*.rb'])).to eq(%w[a/x.rb a/z.txt b/y.rb])
      expect(discovery.errors).to eq([])
    end
  end

  it 'names its label in the error of a pattern that matches nothing' do
    discover({ 'a/x.rb' => '' }, label: 'boundaries.yaml_references') do |discovery|
      discovery.files(['nowhere/*'])

      expect(discovery.errors).to eq(['boundaries.yaml_references nowhere/* matches no file (fix or remove the pattern)'])
    end
  end

  it 'reports a pattern and an unreadable path once however many calls name them' do
    discover({ 'a/x.rb' => '' }) do |discovery|
      2.times { discovery.files(['nowhere/*', 'a/*']) }

      expect(discovery.errors).to eq(['boundaries.sources nowhere/* matches no file (fix or remove the pattern)'])
    end
  end

  it 'applies exclude and keeps the other matches as matched' do
    discover({ 'a/x.rb' => '', 'a/y.rb' => '' }, exclude: ['a/y.rb']) do |discovery|
      expect(discovery.files(['a/*'])).to eq(['a/x.rb'])
      expect(discovery.matched).to eq(Set['a/x.rb'])
    end
  end

  it 'drops a path that reaches another matched path through a symlinked directory or a linked file' do
    discover({ 'a/x.rb' => '' }) do |discovery, root|
      root.join('b').make_symlink('a')
      root.join('x.rb').make_symlink('a/x.rb')

      expect(discovery.files(['a/*.rb', 'b/*.rb', '*.rb'])).to eq(['a/x.rb'])
      expect(discovery.matched).to eq(Set['a/x.rb', 'b/x.rb', 'x.rb'])
    end
  end

  it 'keeps a link whose target is not matched' do
    discover({ 'a/x.rb' => '' }) do |discovery, root|
      root.join('b').make_symlink('a')

      expect(discovery.files(['b/*.rb'])).to eq(['b/x.rb'])
    end
  end

  it 'resolves the real path of each directory once and none of the regular files' do
    calls = []
    allow(File).to receive(:realpath).and_wrap_original do |original, *args|
      calls << args.first
      original.call(*args)
    end

    discover({ 'a/x.rb' => '', 'a/y.rb' => '', 'a/b/z.rb' => '', 'c/w.rb' => '' }) do |discovery|
      expect(discovery.files(['**/*.rb'])).to eq(%w[a/b/z.rb a/x.rb a/y.rb c/w.rb])
    end

    expect(calls.grep(/\.rb\z/)).to be_empty
    expect(calls.size).to eq(4)
  end

  it 'tells a match that could not be read from one that exclude removed' do
    discover({ 'a/x.rb' => '', 'a/y.rb' => '' }, exclude: ['a/y.rb']) do |discovery, root|
      root.join('a/l.rb').make_symlink('/nonexistent')
      discovery.files(['a/x.rb', 'a/y.rb'])

      expect(discovery.failed?(['a/x.rb', 'a/y.rb'])).to be(false)
      discovery.files(['a/l.rb'])

      expect(discovery.failed?(['a/l.rb'])).to be(true)
    end
  end
end
