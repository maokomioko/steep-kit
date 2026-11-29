RSpec.shared_context 'with a steep-kit fixture' do
  let(:root) { Pathname(Dir.mktmpdir) }
  let(:files) { {} }
  let(:fixture_config) { FixtureHelper::DEFAULT_CONFIG }

  before { write_fixture(root, files, fixture_config) }

  after { FileUtils.remove_entry(root) if root.exist? }
end
