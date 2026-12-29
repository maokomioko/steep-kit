RSpec.describe SteepKit::Boundaries::FileKinds do
  def kind(path, first_line = nil, ruby_extensions: [])
    described_class.new(ruby_extensions:).kind(path) { first_line }
  end

  describe '.erb? and .extensionless?' do
    it 'tell an ERB template and a path without an extension' do
      expect(described_class.erb?('app/views/x.html.erb')).to be(true)
      expect(described_class.erb?('app/views/x.erb.rb')).to be(false)
      expect([described_class.extensionless?('bin/setup'), described_class.extensionless?('.tool')]).to all(be(true))
      expect([described_class.extensionless?('bin/tool.'), described_class.extensionless?('bin/tool.sh')]).to all(be(false))
    end
  end

  describe '.shebang' do
    it 'returns the first line when it starts with #! and drops trailing whitespace' do
      expect(described_class.shebang("#!/bin/sh\r\necho hi\n")).to eq('#!/bin/sh')
      expect(described_class.shebang('#!/bin/sh')).to eq('#!/bin/sh')
      expect(described_class.shebang("#! /bin/sh  \n")).to eq('#! /bin/sh')
    end

    it 'returns nothing for any other first line' do
      expect(
        [nil, '', "puts 1\n", " #!/bin/sh\n", "\uFEFF#!/bin/sh\n", "\n#!/bin/sh\n"].map { |text| described_class.shebang(text) }
      ).to all(be_nil)
    end

    it 'reads at most 1024 bytes of the line' do
      expect(described_class.shebang("#!/bin/#{'a' * 2000}\n").bytesize).to eq(1024)
    end

    it 'keeps a line whose bytes are not valid UTF-8 readable' do
      expect(described_class.shebang("#!/usr/bin/\xFF sh\n".b)).to eq("#!/usr/bin/\uFFFD sh")
    end
  end

  describe '.interpreter' do
    {
      '#!/usr/bin/env ruby' => 'ruby',
      '#!/usr/bin/env rails runner' => 'rails',
      '#!/usr/bin/env -S bundle exec rails runner' => 'bundle',
      '#!/usr/bin/env -S ruby -w' => 'ruby',
      '#!/usr/bin/env FOO=1 bash' => 'bash',
      '#!/usr/bin/env -i node' => 'node',
      '#!/usr/bin/env -u HOME bash' => 'home',
      '#!/usr/bin/env python3.11' => 'python',
      '#!/usr/bin/ruby2.7' => 'ruby',
      '#!/usr/bin/env RUBY' => 'ruby',
      '#!/usr/bin/env ts-node' => 'ts-node',
      '#! /bin/bash' => 'bash',
      '#!/bin/sh -e' => 'sh',
      '#!/home/ruby/bin/python' => 'python',
      '#!/usr/bin/env' => '',
      '#!' => ''
    }.each do |line, interpreter|
      it "reads #{line} as #{interpreter.inspect}" do
        expect(described_class.interpreter(line)).to eq(interpreter)
      end
    end

    it 'keeps a name that is only a version' do
      expect(described_class.interpreter('#!/usr/bin/3')).to eq('3')
    end
  end

  describe '#kind' do
    it 'reads .erb as ERB whatever the first line says' do
      expect(kind('app/x.html.erb', "#!/bin/sh\n")).to eq(:erb)
    end

    it 'reads the built-in Ruby extensions and ruby_extensions as Ruby without reading the file' do
      names = %w[a.rb a.rake config.ru a.gemspec a.builder a.jbuilder a.thor a.rabl a.axlsx]

      expect(names.map { |name| described_class.new(ruby_extensions: ['axlsx']).kind(name) { raise 'read' } }).to all(eq(:ruby))
    end

    it 'reads a file with another extension as one the engine does not read' do
      expect(%w[a.sh a.sql a.haml a.slim a.RB a.ERB a. a.axlsx].map { |name| kind(name) }).to all(eq(:other))
    end

    it 'leaves a file with another extension out when its shebang names a foreign interpreter' do
      expect(kind('a.sh', "#!/bin/sh\n")).to eq(:left_out)
      expect(kind('a.sh', "#!/usr/bin/env ruby\n")).to eq(:other)
    end

    it 'reads an extensionless file as Ruby unless its shebang names a foreign interpreter' do
      expect([kind('bin/a', nil), kind('bin/a', "puts 1\n"), kind('Gemfile'), kind('.tool'), kind('bin/a', "#!/usr/bin/env rake\n")]).to all(eq(:ruby))
      foreign = %w[sh bash zsh dash ash ksh csh tcsh fish python pypy perl node nodejs deno bun tsx ts-node php lua luajit awk gawk mawk sed expect tclsh osascript pwsh Rscript]

      expect(foreign.map { |name| kind('bin/a', "#!/usr/bin/env #{name}\n") }).to all(eq(:left_out))
    end
  end

  describe '#candidate?' do
    it 'covers Ruby, ERB and the template languages the engine cannot read' do
      kinds = described_class.new(ruby_extensions: ['axlsx'])

      expect(%w[a.rb a.rake a.erb a.html.erb a.haml a.slim a.axlsx].map { |path| kinds.candidate?(path) }).to all(be(true))
      expect(%w[a.sh a.sql a.md Gemfile bin/setup a.RB].map { |path| kinds.candidate?(path) }).to all(be(false))
    end
  end
end
