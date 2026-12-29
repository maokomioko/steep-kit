RSpec.describe SteepKit::Boundaries::Scanner do
  def scan(source, path: 'lib/x.rb')
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      root.join(path).dirname.mkpath
      root.join(path).write(source)
      scanner = described_class.new(root:, associations: SteepKit::Boundaries::Associations.new(root:, inflections: nil))
      return scanner.call(path)
    end
  end

  def defined_names(source)
    scan(source).first.definitions.map(&:fqn)
  end

  describe 'definitions' do
    it 'qualifies nested, compact, absolute and single-segment headers' do
      source = "module A\n  module B\n    class C\n    end\n  end\nend\nclass D::E\nend\nclass ::F\nend\n"

      expect(defined_names(source)).to eq(%w[A A::B A::B::C D::E F])
    end

    it 'pushes one scope for a compact header, so nested names are relative to the whole path' do
      expect(defined_names("class A::B\n  class C\n  end\nend\n")).to eq(%w[A::B A::B::C])
    end

    it 'anchors a compact header inside a scope under the scope that already has its first segment' do
      source = "module Shop\n  class Widget\n  end\n\n  class Widget::Sub\n  end\nend\n"

      expect(defined_names(source)).to eq(%w[Shop Shop::Widget Shop::Widget::Sub])
    end

    it 'uses the written path for a compact header whose first segment is not known in any scope' do
      expect(defined_names("module Shop\n  class Other::Sub\n  end\nend\n")).to eq(%w[Shop Other::Sub])
    end

    it 'knows names defined later in the file' do
      source = "module Shop\n  class Widget::Sub\n  end\n\n  class Widget\n  end\nend\n"

      expect(defined_names(source)).to eq(%w[Shop Shop::Widget::Sub Shop::Widget])
    end

    it 'records constant writes of every form' do
      source = "module A\n  X = 1\n  Y ||= 2\n  Z::W = 3\n  ::V = 4\n  P, Q = 1, 2\nend\n"

      expect(defined_names(source)).to eq(%w[A A::X A::Y Z::W V A::P A::Q])
    end

    it 'defines nothing for a header with a dynamic part but still reads its body' do
      scan_result, = scan("class self::Foo\n  Widget.new\nend\n")

      expect(scan_result.definitions).to be_empty
      expect(scan_result.references.map(&:names)).to eq([['Widget']])
    end

    it 'records how many segments a header wrote' do
      scan_result, = scan("module A\n  class B::C\n  end\nend\n")

      expect(scan_result.definitions.map(&:written)).to eq([1, 2])
    end
  end

  describe 'references' do
    it 'records one reference per constant path and the scopes it appears in, innermost first' do
      scan_result, = scan("module A\n  module B\n    X = C::D::E\n  end\nend\n")

      expect(scan_result.references).to contain_exactly(have_attributes(names: %w[C D E], scopes: %w[A::B A], absolute: false, line: 3))
    end

    it 'marks leading :: as absolute' do
      scan_result, = scan("X = ::A::B\n")

      expect(scan_result.references).to contain_exactly(have_attributes(names: %w[A B], absolute: true))
    end

    it 'visits the superclass in the enclosing scope' do
      scan_result, = scan("module A\n  class B < C\n  end\nend\n")

      expect(scan_result.references).to contain_exactly(have_attributes(names: ['C'], scopes: ['A']))
    end

    it 'does not look inside comments, plain strings or symbols' do
      scan_result, = scan("# Foo\nX = 'Foo::Bar'\nY = :Foo\nZ = \"Foo \#{1}\"\n")

      expect(scan_result.references).to be_empty
    end
  end

  describe 'errors' do
    it 'returns syntax errors with path and line instead of a scan' do
      scan_result, errors = scan("class A\n  def\nend\n")

      expect(scan_result).to be_nil
      expect(errors.first).to match(%r{\Alib/x\.rb:\d+: syntax error: })
    end

    it 'sorts the syntax errors of one file by line' do
      _, errors = scan("class A\n  def\nend\n")

      expect(errors.map { |error| error[%r{\Alib/x\.rb:(\d+):}, 1].to_i }).to eq([1, 2, 3])
    end

    it 'reports a file nested too deeply to analyze as an error of that file' do
      scan_result, errors = scan("#{'[' * 8000}#{']' * 8000}\n")

      expect(scan_result).to be_nil
      expect(errors).to eq(['lib/x.rb: too deeply nested to analyze'])
    end

    it 'does not hide an engine failure' do
      allow(SteepKit::Boundaries::Walker).to receive(:new).and_raise(RuntimeError, 'engine bug')

      expect { scan("X = 1\n") }.to raise_error(RuntimeError, 'engine bug')
    end

    it 'returns ERB definitions as none' do
      scan_result, = scan("<%= Widget %>\n", path: 'app/views/a.erb')

      expect(scan_result.definitions).to be_empty
      expect(scan_result.references).to contain_exactly(have_attributes(names: ['Widget'], scopes: [], line: 1))
    end
  end
end
