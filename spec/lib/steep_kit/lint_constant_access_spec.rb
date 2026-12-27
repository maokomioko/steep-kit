RSpec.describe SteepKit::LintConstantAccess do
  def run_lint(files, subdirectory = '.')
    Dir.mktmpdir do |dir|
      root = write_fixture(Pathname(dir).join(subdirectory).tap(&:mkpath).cleanpath, files)
      config = SteepKit::Config.load(root:)
      analyses = SteepKit::SourceFiles.new(root:).analyses(config.signature_paths)
      stdout = StringIO.new
      stderr = StringIO.new
      status = described_class.new(config:, stdout:, stderr:).run(analyses)
      return [status, stdout.string, stderr.string]
    end
  end

  let(:constants_source) do
    <<~RUBY
      module Orders
        STATUSES = {
          draft: 'draft',
          pending: 'pending',
          cancelled: 'canceled'
        }.freeze
      end
    RUBY
  end

  describe '#run' do
    it 'passes when every literal key exists, ignoring dynamic access' do
      status, stdout, stderr = run_lint(
        'app/constants/orders.rb' => constants_source,
        'app/actions/export.rb' => <<~RUBY,
          class Export
            def call(key)
              [Orders::STATUSES[:cancelled], Orders::STATUSES[key]]
            end
          end
        RUBY
        'spec/export_spec.rb' => <<~RUBY
          describe 'export' do
            let(:status) { Orders::STATUSES.fetch(:pending, 'x') }
          end
        RUBY
      )

      expect(status).to eq(0)
      expect(stdout).to include('lint-constant-access: all record-constant keys resolve')
      expect(stderr).to be_empty
    end

    it 'fails on unknown literal keys anywhere in the workspace, checked paths or not' do
      status, _, stderr = run_lint(
        'app/constants/orders.rb' => constants_source,
        'app/actions/export.rb' => "class Export\n  def call\n    Orders::STATUSES[:canceled]\n  end\nend\n",
        'spec/export_spec.rb' => "describe 'export' do\n  it { expect(Orders::STATUSES.fetch(:pendign)).to be }\nend\n"
      )

      expect(status).to eq(1)
      expect(stderr).to include('lint-constant-access: 2 violation(s):')
      expect(stderr).to include('app/actions/export.rb:3: :canceled is not a key of Orders::STATUSES (keys: cancelled, draft, pending)')
      expect(stderr).to include('spec/export_spec.rb:2: :pendign is not a key of Orders::STATUSES')
    end

    it 'honours explicit record annotations on computed constants' do
      status, _, stderr = run_lint(
        'app/constants/lookup.rb' => "module Lookup\n  TABLE = build_table #: { known: ::String }\nend\n",
        'app/actions/use.rb' => "class Use\n  def call = Lookup::TABLE[:unknown]\nend\n"
      )

      expect(status).to eq(1)
      expect(stderr).to include('app/actions/use.rb:2: :unknown is not a key of Lookup::TABLE (keys: known)')
    end

    it 'lints cross-file aliases of record constants, nested or top-level' do
      status, _, stderr = run_lint(
        'app/constants/orders.rb' => constants_source,
        'app/constants/shortcuts.rb' => "module Shortcuts\n  module Billing\n    STATUSES = Orders::STATUSES\n  end\nend\n",
        'app/constants/top.rb' => "TOP_STATUSES = ::Orders::STATUSES\n",
        'app/actions/export.rb' => <<~RUBY
          class Export
            def call
              [Shortcuts::Billing::STATUSES[:pending], Shortcuts::Billing::STATUSES[:missing], TOP_STATUSES[:gone]]
            end
          end
        RUBY
      )

      expect(status).to eq(1)
      expect(stderr).to include('app/actions/export.rb:3: :missing is not a key of Shortcuts::Billing::STATUSES (keys: cancelled, draft, pending)')
      expect(stderr).to include('app/actions/export.rb:3: :gone is not a key of TOP_STATUSES (keys: cancelled, draft, pending)')
      expect(stderr).to include('2 violation(s)')
    end

    it 'matches each reference by exact byte column and works under paths with glob characters' do
      files = {
        'app/constants/limits.rb' => "module Foo\n  LIMITS = { a: 1, b: 2 }.freeze\nend\nmodule Bar\n  LIMITS = build\nend\n",
        'app/actions/use.rb' => "class Use\n  def call\n    z = Bar::LIMITS[:zz]; x = 'ååå😀'; u = Foo::LIMITS[:bad]\n  end\nend\n"
      }
      status, _, stderr = run_lint(files, 'ws [x]')

      expect(status).to eq(1)
      expect(stderr).to include('1 violation(s)', 'app/actions/use.rb:3: :bad is not a key of Foo::LIMITS')
    end

    it 'ignores generic-hash constants and unrelated call shapes' do
      status, stdout, = run_lint(
        'app/constants/mixed.rb' => "module Mixed\n  BY_NAME = { 'a' => 1, 'b' => 2 }.freeze\nend\n",
        'app/actions/use.rb' => "class Use\n  def call = [Mixed::BY_NAME[:whatever], Mixed::BY_NAME.keys]\nend\n"
      )

      expect(status).to eq(0)
      expect(stdout).to include('all record-constant keys resolve')
    end

    it 'checks literal symbol keys passed to values_at, slice, except, and key?' do
      status, _, stderr = run_lint(
        'app/constants/orders.rb' => constants_source,
        'app/actions/export.rb' => <<~RUBY
          class Export
            def call
              Orders::STATUSES.values_at(:draft, :bogus)
              Orders::STATUSES.except(:nope)
              Orders::STATUSES.slice(:pending, :missing)
              Orders::STATUSES.key?(:ghost)
            end
          end
        RUBY
      )

      expect(status).to eq(1)
      expect(stderr).to include('lint-constant-access: 4 violation(s):', ':bogus', ':nope', ':missing', ':ghost')
    end
  end
end
