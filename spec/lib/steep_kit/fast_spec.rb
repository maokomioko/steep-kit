require 'open3'
require 'rbconfig'

RSpec.describe SteepKit::Fast do
  include_context 'with a steep-kit fixture'

  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }

  describe '#run argument forwarding' do
    let(:recorded) { [] }
    let(:cli_runner) do
      ->(argv) do
        recorded.replace(argv)
        0
      end
    end

    it 'forwards --validate=skip, jobs, configured fast_group, and file patterns' do
      config = SteepKit::Config.new(root:, signature_paths: ['app'], steep: { fast_group: 'app' })
      fast = described_class.new(root:, config:, stdout:, stderr:, cli_runner:)

      expect(fast.run(['-j', '4', 'app/example.rb'])).to eq(0)
      expect(recorded).to eq(['check', '--no-daemon', '--validate=skip', '-j', '4', '--group=app', 'app/example.rb'])
    end

    it 'allows --group to override config and omits --group when neither is set' do
      fast = described_class.new(root:, stdout:, stderr:, cli_runner:)

      expect(fast.run(['app/example.rb'])).to eq(0)
      expect(recorded).to eq(['check', '--no-daemon', '--validate=skip', '-j', ENV.fetch('STEEP_JOBS', '2'), 'app/example.rb'])

      expect(fast.run(['--group=lib', 'lib/a.rb'])).to eq(0)
      expect(recorded).to include('--group=lib', 'lib/a.rb')
    end
  end

  describe '#run against Steep' do
    let(:files) do
      {
        'Steepfile' => <<~RUBY,
          require 'steep_kit/steep'
          SteepKit::Steep.setup(root: __dir__)

          target :app do
            disable_collection
            check 'app', inline: true
          end
        RUBY
        'app/good.rb' => "class Good\n  # @rbs () -> String\n  def name = 'ok'\nend\n",
        'app/bad.rb' => "class Bad\n  # @rbs () -> String\n  def name = 123\nend\n"
      }
    end

    def run_fast(*args)
      lib = File.expand_path('../../../lib', __dir__)
      exe = File.expand_path('../../../exe/steep-kit', __dir__)

      Open3.capture3(RbConfig.ruby, '-I', lib, exe, 'fast', '-j', '1', *args, chdir: root)
    end

    it 'checks selected Ruby files and reports type errors' do
      out, err, status = run_fast('app/good.rb')
      expect(status.exitstatus).to eq(0), out + err
      expect(out).to include('No type error detected')

      out, err, status = run_fast('app/bad.rb')
      expect(status.exitstatus).to eq(1), out + err
      expect(out).to include('Ruby::MethodBodyTypeMismatch')
    end

    it 'rejects directories and unmatched globs cleanly' do
      _, err, status = run_fast('app')
      expect(status.exitstatus).to eq(1)
      expect(err).to include("steep-kit fast: app is a directory; use a file or a quoted glob such as 'app/**/*.rb'")

      _, err, status = run_fast('app/nope/*.rb')
      expect(status.exitstatus).to eq(1)
      expect(err).to include('steep-kit fast: app/nope/*.rb selects no files')
    end
  end
end
