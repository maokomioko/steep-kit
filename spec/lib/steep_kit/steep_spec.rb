require 'rbconfig'
require 'steep_kit/steep'

RSpec.describe 'steep_kit/steep' do # rubocop:disable RSpec/DescribeClass -- a require entry point, not a class
  it 'loads the Steepfile surface and pins UTF-8 in a locale-less process' do
    script = "require 'steep_kit/steep'; " \
             "print [Encoding.default_external, defined?(SteepKit::Config), defined?(SteepKit::Steep)].join(' ')"
    lib = File.expand_path('../../../lib', __dir__)
    output = IO.popen({ 'LANG' => 'C', 'LC_ALL' => 'C' }, [RbConfig.ruby, '-I', lib, '-e', script], &:read)

    expect(output).to eq('UTF-8 constant constant')
  end

  context 'when SteepKit::Steep.setup runs with a patch disabled' do
    before do
      allow(SteepKit::SignatureOnly).to receive(:install!)
      allow(SteepKit::TypeNameResolver).to receive(:install!)
      allow(SteepKit::SignatureIndex).to receive(:install!)
      allow(SteepKit::SourceCache).to receive(:install!)
      allow(SteepKit::ConcernClassMethods::SteepPatch).to receive(:install!)
    end

    it 'loads config and installs only the enabled Steep patches' do
      with_fixture({}, "signature_paths: [app]\nsteep:\n  compact_completed_typing: false\n") do |root|
        config = SteepKit::Steep.setup(root:)

        expect(config.signature_paths).to eq(['app'])
        expect(SteepKit::SignatureOnly).to have_received(:install!)
        expect(SteepKit::TypeNameResolver).to have_received(:install!)
        expect(SteepKit::SignatureIndex).to have_received(:install!)
        expect(SteepKit::ConcernClassMethods::SteepPatch).to have_received(:install!)
        expect(SteepKit::SourceCache).not_to have_received(:install!)
      end
    end
  end
end
