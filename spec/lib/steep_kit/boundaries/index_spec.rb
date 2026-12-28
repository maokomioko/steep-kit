RSpec.describe SteepKit::Boundaries::Index do
  describe 'scopes' do
    it 'stops only at names the same file defines' do
      files = shop_files.merge('packs/a/models/other.rb' => "class Mine\n  Widget = 1\nend\n")

      expect(refs("class Mine\n  X = Widget\nend\n", files:)).to include('packs/a/models/mine.rb:2 Widget -> packs/b (constant)')
    end

    it 'searches the innermost scope first' do
      files = shop_files.merge('packs/b/public/models/shop/mine/thing.rb' => "module Shop\n  class Mine\n    class Thing\n    end\n  end\nend\n")

      expect(refs("module Shop\n  class Mine\n    X = Thing\n  end\nend\n", files:).grep(/Thing/)).to eq(['packs/a/models/mine.rb:3 Shop::Mine::Thing -> packs/b (constant)'])
    end

    it 'has no reference for a file that defines its own constant' do
      analysis = analyze_boundaries(base_files.merge('packs/a/models/mine.rb' => "class Mine\nend\n"))

      expect(analysis.references.map(&:path)).not_to include('packs/a/models/mine.rb')
    end

    it 'lets a nested definition in a rake file shadow a foreign constant' do
      files = base_files.merge('packs/a/tasks/x.rake' => "module Mine\n  class Widget\n  end\n\n  X = Widget\nend\n")

      expect(cross_references(files).grep(%r{\Apacks/a/tasks/x.rake})).to be_empty
    end
  end

  describe 'which definition owns a file' do
    it 'ignores underscores and case in directory names' do
      files = base_files.merge('packs/b/public/models/my_ns/thing.rb' => "class Thing\nend\nmodule MyNs\n  class Thing\n  end\nend\n")

      expect(refs("class Mine\n  X = MyNs::Thing\nend\n", files:)).to eq(['packs/a/models/mine.rb:2 MyNs::Thing -> packs/b (constant)'])
    end

    it 'prefers the shallower definition when directories do not decide' do
      files = base_files.merge('packs/b/public/models/thing.rb' => "module Ns\n  class Thing\n  end\nend\nclass Thing\nend\n")

      expect(refs("class Mine\n  X = Thing\nend\n", files:)).to eq(['packs/a/models/mine.rb:2 Thing -> packs/b (constant)'])
    end

    it 'keeps the first of equal candidates' do
      files = base_files.merge('packs/b/public/models/thing.rb' => "class Foo::Thing\nend\nclass Bar::Thing\nend\n")

      expect(refs("class Mine\n  X = Foo::Thing\nend\n", files:)).to eq(['packs/a/models/mine.rb:2 Foo::Thing -> packs/b (constant)'])
    end

    it 'counts only contiguous trailing directory matches' do
      files = base_files.merge('packs/b/public/models/top/other/thing.rb' => "module Top\n  module Mid\n    class Thing\n    end\n  end\nend\nclass Thing\nend\n")

      expect(refs("class Mine\n  X = Thing\nend\n", files:)).to eq(['packs/a/models/mine.rb:2 Thing -> packs/b (constant)'])
    end

    it 'reads the namespace from the innermost segment outward' do
      source = "module Outer\n  module Inner\n    class Thing\n    end\n  end\nend\nThing = Outer::Inner::Thing\n"
      files = base_files.merge('packs/b/public/models/outer/inner/thing.rb' => source)

      expect(refs("class Mine\n  X = Outer::Inner::Thing\nend\n", files:)).to eq(['packs/a/models/mine.rb:2 Outer::Inner::Thing -> packs/b (constant)'])
    end
  end
end
