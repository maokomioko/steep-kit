RSpec.describe SteepKit::CLI do
  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }
  let(:action_source) { FixtureHelper::ACTION_SOURCE }

  def cli_for(root)
    described_class.new(root:, stdout:, stderr:)
  end

  describe '#run' do
    it 'generates projected signatures and reports the counts' do
      with_fixture('app/models/order.rb' => "class Order\n  alias label name\nend\n") do |root|
        status = cli_for(root).run(['generate'])

        expect(status).to eq(0)
        expect(stdout.string).to include('steep-kit generate: sig/projected wrote 1 and removed 0 file(s)')
        expect(root.join('sig/projected/app/models/order.rbs')).to exist
      end
    end

    it 'runs the check pipeline by default' do
      with_fixture('app/actions/create.rb' => action_source) do |root|
        cli = cli_for(root)
        cli.run(['generate'])
        status = cli.run([])

        expect(status).to eq(0)
        expect(stdout.string).to include('all inline annotations are within the native grammar')
        expect(stdout.string).to include('sig/projected: up to date')
      end
    end

    it 'rejects positional arguments and unknown options on generate' do
      with_fixture('app/actions/create.rb' => action_source) do |root|
        expect(cli_for(root).run(['generate', 'app/actions/create.rb'])).to eq(1)
        expect(stderr.string).to include('steep-kit generate: invalid argument: app/actions/create.rb')

        expect(cli_for(root).run(%w[generate --nope])).to eq(1)
        expect(stderr.string).to include('steep-kit generate: invalid option: --nope')
      end
    end

    it 'surfaces path errors with the program prefix' do
      with_fixture do |root|
        status = cli_for(root).run([])

        expect(status).to eq(1)
        expect(stderr.string).to include('steep-kit: source path does not exist: app')
      end
    end

    it 'passes rbs-rails model names through and rejects options' do
      with_fixture do |root|
        expect(cli_for(root).run(%w[rbs-rails --all])).to eq(1)
        expect(stderr.string).to include('steep-kit rbs-rails: invalid option: --all')

        expect(cli_for(root).run(%w[rbs-rails Order])).to eq(1)
        expect(stderr.string).to include('steep-kit rbs-rails: bin/rails not found')
      end
    end

    it 'emits classic RBS via the emit subcommand' do
      with_fixture({ 'lib/demo.rb' => "class Demo\n  # @rbs () -> ::String\n  def name = 'demo'\nend\n" }, "signature_paths: [lib]\n") do |root|
        expect(cli_for(root).run(%w[emit --help])).to eq(0)
        expect(stdout.string).to include('Usage: steep-kit emit')
        expect(cli_for(root).run(%w[emit --out=sig/demo.rbs])).to eq(0)
        expect(stdout.string).to include('emit: wrote sig/demo.rbs')
        expect(cli_for(root).run(%w[emit --out=sig/demo.rbs --check])).to eq(0)
      end
    end

    it 'runs lint-boundaries from the boundaries section' do
      with_fixture(base_files, boundaries_config) do |root|
        expect(cli_for(root).run(%w[lint-boundaries])).to eq(0)
        expect(stdout.string).to include('lint-boundaries: 0 cross-package references respect the boundaries of 2 packages')

        expect(cli_for(root).run(%w[lint-boundaries --help])).to eq(0)
        expect(stdout.string).to include('Usage: steep-kit lint-boundaries — check package boundaries (dependencies, privacy, visibility) from `boundaries:`')
      end
    end

    it 'fails lint-boundaries with problems and rejects arguments' do
      with_fixture(base_files.merge('packs/a/package.yml' => "dependencies: []\n", 'packs/a/x.rb' => "Widget\n"), boundaries_config) do |root|
        expect(cli_for(root).run(%w[lint-boundaries])).to eq(1)
        expect(stderr.string).to include('lint-boundaries: 1 violation(s):')

        expect(cli_for(root).run(%w[lint-boundaries extra])).to eq(1)
        expect(stderr.string).to include('steep-kit lint-boundaries: invalid argument: extra')
      end
    end

    it 'refuses lint-boundaries without a boundaries section' do
      with_fixture do |root|
        expect(cli_for(root).run(%w[lint-boundaries])).to eq(1)
        expect(stderr.string).to include('steep-kit lint-boundaries: boundaries is not configured in the steep-kit config')
      end
    end

    it 'prints version, usage, fast usage, and unknown command errors' do
      with_fixture do |root|
        expect(cli_for(root).run(['--version'])).to eq(0)
        expect(stdout.string).to include("steep-kit #{SteepKit::VERSION}")

        expect(cli_for(root).run(['--help'])).to eq(0)
        expect(stdout.string).to include('Usage: steep-kit').and include('lint-boundaries').and include('RBS collection, package boundaries, inline lint')

        expect(cli_for(root).run(%w[fast --help])).to eq(0)
        expect(stdout.string).to include('Usage: steep-kit fast')

        expect(cli_for(root).run(['unknown'])).to eq(1)
        expect(stderr.string).to include('steep-kit unknown: unknown command: unknown')
      end
    end
  end
end
