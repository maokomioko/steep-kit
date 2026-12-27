RSpec.describe SteepKit::Emit do
  let(:gem_files) do
    {
      'demo-client.gemspec' => "Gem::Specification.new { |s| s.name = 'demo-client' }\n",
      'lib/demo/client.rb' => <<~RUBY
        module Demo
          VERSION = '1.0.0'.freeze
          ENDPOINTS = { orders: '/orders' }.freeze

          class Client
            attr_reader :base_url #: ::String

            # @rbs (base_url: ::String) -> void
            def initialize(base_url:)
              @base_url = base_url
            end

            # @rbs (::String id) -> ::Hash[::Symbol, untyped]
            def fetch(id) = {}

            alias get fetch

            private

            def secret_helper = nil
          end
        end
      RUBY
    }
  end

  let(:gem_config) { "signature_paths:\n  - lib\n" }

  let(:expected_emit_lines) do
    [
      'VERSION: ::String',
      'ENDPOINTS: { orders: ::String }',
      'attr_reader base_url: ::String',
      'def initialize: (base_url: ::String) -> void',
      'def fetch: (::String id) -> ::Hash[::Symbol, untyped]',
      'alias get fetch'
    ]
  end

  let(:visibility_source) do
    <<~RUBY
      module Box
        extend self
        # @rbs () -> ::String
        def label = 'box'
        def hidden_one = nil
        private :hidden_one
        private def hidden_two = nil
      end
    RUBY
  end

  it 'emits a classic RBS file from inline sources, literal constants, and projections, omitting private defs' do
    with_fixture(gem_files, gem_config) do |root|
      status = described_class.new(config: SteepKit::Config.load(root:), stdout: StringIO.new, stderr: StringIO.new).run([])
      rbs = root.join('sig/demo-client.rbs').read

      expect(status).to eq(0)
      expect(rbs).to include(*expected_emit_lines)
      expect(rbs).not_to include('secret_helper')
    end
  end

  it 'supports --check mode for CI freshness verification and --out overrides' do
    with_fixture(gem_files, gem_config) do |root|
      config = SteepKit::Config.load(root:)
      stdout = StringIO.new
      stderr = StringIO.new
      emitter = described_class.new(config:, stdout:, stderr:)

      expect(emitter.run(['--out', 'sig/custom.rbs', '--check'])).to eq(1)
      expect(stderr.string).to include('sig/custom.rbs is stale')

      expect(emitter.run(['--out', 'sig/custom.rbs'])).to eq(0)
      expect(emitter.run(['--out', 'sig/custom.rbs', '--check'])).to eq(0)
    end
  end

  it 'emits extend self and omits symbol-arg and inline private methods' do
    with_fixture({ 'lib/box.rb' => visibility_source }, gem_config) do |root|
      rbs = described_class.new(config: SteepKit::Config.load(root:), stdout: StringIO.new, stderr: StringIO.new).render

      expect(rbs).to include('extend ::Box', 'def label: () -> ::String')
      expect(rbs).not_to include('hidden_one', 'hidden_two')
    end
  end
end
