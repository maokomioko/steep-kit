require 'open3'
require 'rbconfig'
require 'steep'
require 'steep_kit/steep'

RSpec.describe SteepKit::SignatureOnly do
  let(:steepfile) do
    <<~RUBY
      require 'steep_kit/steep'

      SteepKit::Steep.setup(root: __dir__)

      Steep::Services::TypeCheckService.prepend(Module.new do
        def typecheck_source(path:, target:)
          raise 'donor body was checked' if path.to_s.include?('donors')

          super
        end
      end)

      target :app do
        disable_collection
        check 'app/checked', inline: true

        group :donors do
          check 'app/donors', inline: true
          configure_code_diagnostics(Steep::Diagnostic::Ruby.silent)
        end
      end
    RUBY
  end
  let(:checked_source) do
    <<~RUBY
      class Checked
        # @rbs () -> String
        def call
          Donor.new.name
        end
      end
    RUBY
  end
  let(:donor_source) do
    <<~RUBY
      class Donor
        # @rbs () -> String
        def name
          123
        end
      end
    RUBY
  end
  let(:arguments) { [] }
  let(:files) do
    {
      'Steepfile' => steepfile,
      'app/checked/checked.rb' => checked_source,
      'app/donors/donor.rb' => donor_source
    }
  end
  let(:result) { run_steep(files, arguments) }

  def run_steep(files, arguments)
    lib = File.expand_path('../../../lib', __dir__)
    command = [RbConfig.ruby, '-I', lib, Gem.bin_path('steep', 'steep'), 'check', '--no-daemon', '-j', '1', *arguments]

    with_fixture(files) { |root| Open3.capture3(*command, chdir: root) }
  end

  it 'resolves donor declarations without checking their bodies' do
    stdout, stderr, status = result

    expect(status.exitstatus).to eq(0), stdout + stderr
    expect(stdout).to include('No type error detected')
    expect(stderr).not_to include('donor body was checked')
  end

  context 'when a checked method returns the wrong type' do
    let(:checked_source) { super().sub('Donor.new.name', '123') }

    it 'reports the body error' do
      stdout, stderr, status = result

      expect(status.exitstatus).to eq(1), stdout + stderr
      expect(stdout).to include('Ruby::MethodBodyTypeMismatch', 'app/checked/checked.rb')
    end
  end

  context 'when a donor declares an unknown type' do
    let(:donor_source) { super().sub('-> String', '-> MissingType') }

    it 'reports the signature error' do
      stdout, stderr, status = result

      expect(status.exitstatus).to eq(1), stdout + stderr
      expect(stdout).to include('Cannot find type `::MissingType`', 'app/donors/donor.rb')
    end
  end

  context 'when only a donor file is requested' do
    let(:arguments) { ['app/donors/donor.rb'] }

    it 'validates its signature without checking its body' do
      stdout, stderr, status = result

      expect(status.exitstatus).to eq(0), stdout + stderr
      expect(stderr).not_to include('donor body was checked')
    end
  end
end
