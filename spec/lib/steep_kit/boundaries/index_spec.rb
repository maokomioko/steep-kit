RSpec.describe SteepKit::Boundaries::Index do
  describe 'scopes' do
    it 'stops only at unowned names the same file defines' do
      files = shop_files.merge('packs/a/tasks/other.rake' => "class Mine\n  Widget = 1\nend\n")

      expect(refs("class Mine\n  X = Widget\nend\n", files:)).to include('packs/a/models/mine.rb:2 Widget -> packs/b (constant)')
    end

    it 'resolves a constant written in another owning file of the same package locally' do
      files = shop_files.merge('packs/a/models/other.rb' => "class Mine\n  Widget = 1\nend\n")

      expect(refs("class Mine\n  X = Widget\nend\n", files:)).to be_empty
    end

    it 'does not fall through to top-level foreign constants when a local prefix shadows the first segment' do
      files = base_files.merge('packs/b/models/foo/bar.rb' => "module Foo\n  class Bar\n  end\nend\n")

      expect(refs("class Mine\n  class Foo\n  end\n\n  X = Foo::Bar\nend\n", files:)).to be_empty
    end

    it 'resolves an enclosing-scope owned prefix before falling through to a public top-level path' do
      files = base_files.merge(
        'packs/b/models/order/billing.rb' => "module Order\n  class Billing\n  end\nend\n",
        'packs/c/package.yml' => manifest, 'packs/c/public/billing/invoice.rb' => "module Billing\n  class Invoice\n  end\nend\n",
        'packs/a/package.yml' => manifest(['packs/c'])
      )

      expect(boundary_violations(files.merge('packs/a/models/order.rb' => "class Order\n  X = Billing::Invoice\nend\n")))
        .to include('packs/a/models/order.rb:2: Order::Billing is private to packs/b (packs/b/models/order/billing.rb)')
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

  describe 'secondary ownership' do
    it 'owns subclassed error classes and value objects defined in multi-definition files' do
      errors = "class PaymentError < StandardError; end\nOrderData = Data.define(:id)\n"
      files = base_files.merge('packs/b/models/errors.rb' => errors)
      source = "class Mine\n  A = PaymentError\n  B = OrderData\nend\n"

      expect(boundary_violations(files.merge('packs/a/models/mine.rb' => source))).to eq(
        [
          'packs/a/models/mine.rb:2: PaymentError is private to packs/b (packs/b/models/errors.rb)',
          'packs/a/models/mine.rb:3: OrderData is private to packs/b (packs/b/models/errors.rb)'
        ]
      )
    end

    it 'owns private constants and helper classes added inside a public namespace' do
      helpers = "module Shop\n  SECRET_TOKEN = 'x'\n  class InternalHelper\n  end\n  module InternalUtils\n    TIMEOUT = 5\n  end\nend\n"
      files = shop_files.merge('packs/b/models/shop/helpers.rb' => helpers)
      source = "class Mine\n  A = Shop::SECRET_TOKEN\n  B = Shop::InternalHelper\n  C = Shop::InternalUtils\nend\n"

      expect(boundary_violations(files.merge('packs/a/models/mine.rb' => source))).to eq(
        [
          'packs/a/models/mine.rb:2: Shop::SECRET_TOKEN is private to packs/b (packs/b/models/shop/helpers.rb)',
          'packs/a/models/mine.rb:3: Shop::InternalHelper is private to packs/b (packs/b/models/shop/helpers.rb)',
          'packs/a/models/mine.rb:4: Shop::InternalUtils is private to packs/b (packs/b/models/shop/helpers.rb)'
        ]
      )
    end

    it 'does not claim reopened stdlib or gem classes in non-matching files' do
      files = base_files.merge(
        'lib/core_ext/string_ext.rb' => "class String\n  def slug = downcase\nend\n",
        'lib/patches/faraday_ext.rb' => "module Faraday\n  class Error\n  end\nend\n"
      )

      expect(refs("class Mine\n  X = [String, Faraday::Error]\nend\n", files:)).to be_empty
    end

    it 'does not claim intermediate namespace wrapper modules under an owned namespace' do
      files = shop_files.merge('packs/b/models/shop/v1/item.rb' => "module Shop\n  module V1\n    class Item\n    end\n  end\nend\n")

      expect(refs("class Mine\n  X = Shop::V1\nend\n", files:)).to eq(['packs/a/models/mine.rb:2 Shop -> packs/b (constant)'])
    end

    it 'does not treat operator updates in another file as duplicate owners' do
      files = shop_files.merge('packs/b/models/shop/items.rb' => "module Shop\n  ITEMS = []\nend\n")

      expect(boundary_errors(files.merge('packs/a/models/mine.rb' => "Shop::ITEMS += [1]\n"))).to eq([])
      expect(boundary_violations(files.merge('packs/a/models/mine.rb' => "Shop::ITEMS += [1]\n")))
        .to include('packs/a/models/mine.rb:1: Shop::ITEMS is private to packs/b (packs/b/models/shop/items.rb)')
    end

    it 'does not own constants defined inside a singleton class' do
      files = base_files.merge('packs/b/models/secret.rb' => "class Secret\n  class << self\n    HIDDEN = 1\n  end\nend\n")
      index = described_class.new(
        scans: { 'packs/b/models/secret.rb' => SteepKit::Boundaries::FileScan.new(
          path: 'packs/b/models/secret.rb',
          definitions: [SteepKit::Boundaries::Definition.new(fqn: '#<Class:Secret>::HIDDEN', line: 3, written: 1, kind: :constant)],
          references: [],
          requires: []
        ) },
        packages: SteepKit::Boundaries::Packages.new(dependencies: { 'packs/b' => [] }, visible_to: {}, public_path: 'public'),
        host: %w[app lib]
      )

      expect(index.owners).to be_empty
      expect(boundary_errors(files)).to eq([])
    end

    it 'does not report duplicate owners when one file defines a secondary constant twice' do
      files = shop_files.merge('packs/b/models/shop/defs.rb' => "module Shop\n  RETRY = 1\n  RETRY = 2\nend\n")

      expect(boundary_errors(files)).to eq([])
      expect(boundary_violations(files.merge('packs/a/models/mine.rb' => "X = Shop::RETRY\n")))
        .to eq(['packs/a/models/mine.rb:1: Shop::RETRY is private to packs/b (packs/b/models/shop/defs.rb)'])
    end

    it 'blocks secondary class ownership when another file defines children under it, but allows self-owned children' do
      shared = shop_files.merge(
        'packs/b/models/shop/sub/leaf.rb' => "module Shop\n  class Sub::Leaf\n  end\nend\n",
        'packs/b/models/shop/zz_extra.rb' => "module Shop\n  class Sub\n    class Other\n    end\n  end\nend\n"
      )
      sole = shop_files.merge('packs/b/models/shop/zz_extra.rb' => "module Shop\n  class Sub\n    class Leaf\n    end\n  end\nend\n")

      expect(refs("X = Shop::Sub\n", files: shared)).to eq(['packs/a/models/mine.rb:1 Shop -> packs/b (constant)'])
      expect(boundary_violations(sole.merge('packs/a/models/mine.rb' => "X = Shop::Sub\n")))
        .to eq(['packs/a/models/mine.rb:1: Shop::Sub is private to packs/b (packs/b/models/shop/zz_extra.rb)'])
    end
  end
end
