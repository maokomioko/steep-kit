RSpec.describe SteepKit::LintInline do
  def run_lint(files)
    with_fixture(files) do |root|
      stdout = StringIO.new
      stderr = StringIO.new
      analyses = SteepKit::SourceFiles.new(root:).analyses(['app'])
      status = described_class.new(stdout:, stderr:).run(analyses)
      [status, stdout.string, stderr.string]
    end
  end

  let(:singleton_members_source) do
    <<~RUBY
      class Example
        class<<self
          attr_accessor :config
          include Helpers
          private def build = new
          if ENV['X']
            def maybe = 1
          end
          def self.twice = 2
          LIMIT = 3
          # @rbs skip
          def skipped = 4
          registry.each { def ignored = 5 }
        end
      end
    RUBY
  end

  let(:singleton_member_failures) do
    [
      'app/example.rb:3: [SingletonClassMember] `attr_accessor` inside `class << self`',
      'app/example.rb:4: [SingletonClassMember] `include` inside `class << self`',
      'app/example.rb:5: [SingletonClassDef] define build as `def self.build`',
      'app/example.rb:7: [SingletonClassDef] define maybe as `def self.maybe`',
      'app/example.rb:9: [SingletonClassDef] move `def self.twice` out of `class << self`',
      'app/example.rb:10: [SingletonClassMember] constant LIMIT inside `class << self`'
    ]
  end

  describe '#run' do
    it 'passes clean annotations' do
      status, stdout, = run_lint(
        'app/example.rb' => <<~RUBY
          class Example
            Row = Struct.new(:key)

            # @rbs (Symbol key) -> String
            def coerce(key) = key.to_s
          end
        RUBY
      )

      expect(status).to eq(0)
      expect(stdout).to include('all inline annotations are within the native grammar')
    end

    it 'fails on native inline diagnostics with file and line context' do
      status, _, stderr = run_lint(
        'app/example.rb' => "class Example\n  # @rbs (broken ->\n  def call(name)\n  end\nend\n"
      )

      expect(status).to eq(1)
      expect(stderr).to match(%r{app/example\.rb:2: \[\w+\]})
    end

    it 'rejects defs in a Data.define/Struct.new do-block' do
      status, _, stderr = run_lint(
        'app/example.rb' => <<~RUBY
          class Example
            Row = Struct.new(:key) do
              def token = key.to_s
            end

            Money = Data.define(:amount) do
              private def cents = amount * 100
            end
          end
        RUBY
      )

      expect(status).to eq(1)
      expect(stderr).to include(
        'lint-inline: 2 diagnostic(s):',
        'app/example.rb:3: [ValueClassBlockDef] define token in a `class CONST < Struct.new(...)` body',
        'app/example.rb:7: [ValueClassBlockDef] define cents in a `class CONST < Data.define(...)` body'
      )
    end

    it 'rejects definitions and other misfiled members inside class << self' do
      status, _, stderr = run_lint('app/example.rb' => singleton_members_source)

      expect(status).to eq(1)
      expect(stderr).to include('lint-inline: 6 diagnostic(s):', *singleton_member_failures)
    end

    it 'allows non-definition DSL calls inside class << self' do
      status, stdout, = run_lint(
        'app/example.rb' => "class Example\n  class << self\n    delegate :call, to: Worker\n  end\nend\n"
      )

      expect(status).to eq(0)
      expect(stdout).to include('all inline annotations are within the native grammar')
    end

    it 'enforces required method types for configured alias rules on both includers and subclasses' do
      SteepKit::Conventions.install(
        SteepKit::Conventions.parse(
          mixins: {
            aliases: [{ for: 'Actions::Base', alias: 'call!', to: 'call', require_typed: true }]
          }
        )
      )

      status, _, stderr = run_lint(
        'app/included.rb' => "class Create\n  include Actions::Base\n  def call(name:)\n  end\nend\n",
        'app/inherited.rb' => "module Actions\n  class Update < Base\n    def call(id:)\n    end\n  end\nend\n",
        'app/typed.rb' => "class Delete < Actions::Base\n  # @rbs (id: Integer) -> void\n  def call(id:)\n  end\nend\n",
        'app/plain.rb' => "class Plain\n  def call(name:)\n  end\nend\n"
      )

      expect(status).to eq(1)
      expect(stderr).to include(
        'lint-inline: 2 diagnostic(s):',
        'app/included.rb:3: [RequiredMethodType] #call needs an inline type (call! is aliased from it)',
        'app/inherited.rb:3: [RequiredMethodType] #call needs an inline type (call! is aliased from it)'
      )
    end

    it 'accepts a configured superclass call' do
      SteepKit::Conventions.install(SteepKit::Conventions.parse(superclasses: { 'Engine.record_base' => 'ApplicationRecord' }))

      status, stdout, = run_lint('app/entry.rb' => "class Entry < Engine.record_base\nend\n")

      expect(status).to eq(0)
      expect(stdout).to include('all inline annotations are within the native grammar')
    end

    it 'accepts `# @rbs skip` above an alias while rejecting unused skips elsewhere' do
      status, _, stderr = run_lint(
        'app/example.rb' => <<~RUBY
          class Example
            # @rbs skip
            alias unresolvable delegated

            # @rbs skip
            alias_method :other, :delegated

            # @rbs skip
            @count = 0
          end
        RUBY
      )

      expect(status).to eq(1)
      expect(stderr).to include('lint-inline: 1 diagnostic(s):', 'app/example.rb:8: [UnusedInlineAnnotation]')
    end

    it 'fails on unparsable Ruby' do
      status, _, stderr = run_lint('app/example.rb' => "class Example\n")

      expect(status).to eq(1)
      expect(stderr).to include('app/example.rb: parse error')
    end
  end
end
