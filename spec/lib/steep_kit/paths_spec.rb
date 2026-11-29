RSpec.describe SteepKit::Paths do
  describe '.within?' do
    it 'accepts the root itself and its descendants, rejecting sibling name prefixes, for Pathnames and Strings' do
      root = Pathname('/repo/app')

      expect(described_class.within?(root, root)).to be(true)
      expect(described_class.within?(Pathname('/repo/app/models/order.rb'), root)).to be(true)
      expect(described_class.within?(Pathname('/repo/apple'), root)).to be(false)
      expect(described_class.within?(Pathname('/repo'), root)).to be(false)
      expect(described_class.within?('app/actions', 'app')).to be(true)
      expect(described_class.within?('apple', 'app')).to be(false)
    end
  end
end
