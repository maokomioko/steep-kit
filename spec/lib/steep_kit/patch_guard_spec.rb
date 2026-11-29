require 'steep_kit/patch_guard'

RSpec.describe SteepKit::PatchGuard do
  let(:stderr) { StringIO.new }

  describe '.prepend_if_compatible?' do
    it 'prepends once when every required method exists' do
      target = Class.new { def work = :original }
      patch = Module.new { def work = [:patched, super] }

      expect(described_class.prepend_if_compatible?(target, patch, required_methods: %i[work], label: 'demo', stderr:)).to be(true)
      expect(described_class.prepend_if_compatible?(target, patch, required_methods: %i[work], label: 'demo', stderr:)).to be(true)
      expect(target.new.work).to eq(%i[patched original])
      expect(stderr.string).to eq('')
    end

    it 'skips and warns cleanly when a required method is missing' do
      target = Class.new
      patch = Module.new { def work = :patched }

      expect(described_class.prepend_if_compatible?(target, patch, required_methods: %i[work], label: 'demo', stderr:)).to be(false)
      expect(target.ancestors).not_to include(patch)
      expect(stderr.string).to include('steep-kit: skipping demo patch', 'missing work')
    end
  end
end
