RSpec.describe SteepKit::Boundaries::Scanner do
  def anchoring_files
    base_files.merge(
      'packs/b/public/models/widget/foo.rb' => "module Widget::Foo\nend\n",
      'packs/b/models/widget/foo/bar/baz.rb' => "module Widget\n  class Foo::Bar::Baz\n  end\nend\n"
    )
  end

  describe 'names defined by a compact header inside a nesting' do
    it 'are known to a header in another file' do
      files = anchoring_files.merge('packs/a/models/y.rb' => "module Widget::Foo::Bar\n  class Baz::Q\n  end\nend\n")

      expect(boundary_violations(files)).to include('packs/a/models/y.rb:2: Widget::Foo::Bar::Baz is private to packs/b (packs/b/models/widget/foo/bar/baz.rb)')
    end

    it 'are known whether the defining header is plain or compact' do
      plain = anchoring_files.merge('packs/b/models/widget/foo/bar/baz.rb' => "class Widget::Foo::Bar::Baz\nend\n")
      files = plain.merge('packs/a/models/y.rb' => "module Widget::Foo::Bar\n  class Baz::Q\n  end\nend\n")

      expect(boundary_violations(files)).to include('packs/a/models/y.rb:2: Widget::Foo::Bar::Baz is private to packs/b (packs/b/models/widget/foo/bar/baz.rb)')
    end
  end

  describe 'a file that needs names from files scanned after it' do
    let(:chain_files) do
      package_set('a' => ['zb'], 'c' => ['zb'], 'd' => ['zb'], 'zb' => []).merge(
        'packs/zb/public/widget.rb' => "module Widget\nend\n",
        'packs/zb/public/widget/foo.rb' => "module Widget::Foo\nend\n",
        'packs/zb/public/widget/foo/c.rb' => "class Widget::Foo::C\nend\n",
        'packs/c/d.rb' => "module Widget\n  class Foo::C\n    class D\n    end\n  end\nend\n"
      )
    end
    let(:source) { "module Widget\n  class Foo::C\n    class D::E\n    end\n  end\nend\n" }

    it 'is judged the same wherever it sorts' do
      first = boundary_violations(chain_files.merge('packs/a/y.rb' => source)).grep(%r{\Apacks/a/})
      last = boundary_violations(chain_files.merge('packs/d/y.rb' => source)).grep(%r{\Apacks/d/})

      expect(first.map { |message| message.gsub('packs/a', 'packs/d') }).to eq(last)
      expect(last).to include('packs/d/y.rb:3: Widget::Foo::C::D is private to packs/c (packs/c/d.rb)')
    end
  end

  describe 'learning rules' do
    it 'anchors on the innermost scope that knows the first name' do
      files = base_files.merge(
        'packs/b/public/models/outer/a.rb' => "module Outer\n  class A\n  end\nend\n",
        'packs/b/public/models/outer/inner/a.rb' => "module Outer\n  module Inner\n    class A\n    end\n  end\nend\n"
      )
      source = "module Outer\n  module Inner\n    class A::B\n    end\n  end\nend\n"

      expect(refs(source, files:).grep(/A /)).to eq(['packs/a/models/mine.rb:3 Outer::Inner::A -> packs/b (nesting)'])
    end

    it 'knows names a nested header defines as an absolute path' do
      files = base_files.merge('packs/b/public/models/zed/inner.rb' => "module Shop\n  class ::Zed::Inner\n  end\nend\n")
      source = "module Zed\n  class Inner::Deep\n  end\nend\n"

      expect(refs(source, files:)).to include('packs/a/models/mine.rb:2 Zed::Inner -> packs/b (nesting)')
    end

    it 'knows names a top-level compact header defines' do
      files = base_files.merge('packs/b/public/models/shop/thing.rb' => "class Shop::Thing\nend\n")

      expect(refs("module Shop\n  class Thing::Sub\n  end\nend\n", files:)).to include('packs/a/models/mine.rb:2 Shop::Thing -> packs/b (nesting)')
    end

    it 'knows every prefix of a defined name' do
      files = base_files.merge(
        'packs/b/public/models/shop/thing/deep.rb' => "class Shop::Thing::Deep\nend\n",
        'packs/a/models/shop/thing/other.rb' => "module Shop\n  class Thing::Other\n  end\nend\n",
        'packs/b/public/models/user.rb' => "class User\n  X = Shop::Thing::Other\nend\n"
      )

      expect(cross_references(files)).to include('packs/b/public/models/user.rb:2 Shop::Thing::Other -> packs/a (constant)')
    end

    it 'anchors a header under a namespace that a compact header in another file defines' do
      files = shop_files.merge('packs/b/public/models/shop/thing/sub.rb' => "module Shop\n  module Thing\n  end\n\n  class Thing::Sub\n  end\nend\n")
      source = "module Shop\n  module Thing\n    class Sub::Deep\n    end\n  end\nend\n"

      expect(refs(source, files:).grep(/Sub/)).to eq(['packs/a/models/mine.rb:3 Shop::Thing::Sub -> packs/b (nesting)'])
    end

    it 'treats a header under Object:: as the top-level name' do
      files = base_files.merge('packs/b/public/models/gadget.rb' => "class Object::Gadget\nend\n")

      expect(refs("X = Gadget\n", files:)).to eq(['packs/a/models/mine.rb:1 Gadget -> packs/b (constant)'])
    end

    it 'restores the enclosing scopes after leaving a class' do
      files = shop_files.merge('packs/b/public/models/shop/mine/thing.rb' => "module Shop\n  class Mine\n    class Thing\n    end\n  end\nend\n")

      expect(refs("module Shop\n  class Mine\n  end\n\n  X = Thing\nend\n", files:).grep(/Thing/)).to eq(['packs/a/models/mine.rb:5 Shop::Thing -> packs/b (constant)'])
    end

    it 'does not pollute known names from an unanchored compact header or its nested classes' do
      base = package_set('a' => ['z'], 'c' => [], 'z' => []).merge(
        'packs/a/01_nested.rb' => "module Outer\n  class Inner::Sub\n    class Deep\n    end\n  end\nend\n",
        'packs/z/public/outer/inner.rb' => "module Outer\n  module Inner\n  end\nend\n"
      )
      sub_files = base.merge('packs/c/public/extra.rb' => "module Inner\n  class Sub::Extra\n  end\nend\n", 'packs/a/models/use.rb' => "X = Sub::Extra\n")
      deep_files = base.merge('packs/c/public/leaf.rb' => "module Inner\n  module Sub\n    class Deep::Leaf\n    end\n  end\nend\n", 'packs/a/models/use.rb' => "X = Deep::Leaf\n")

      expect(cross_references(sub_files).grep(%r{\Apacks/a/models/use\.rb})).to eq(['packs/a/models/use.rb:1 Sub::Extra -> packs/c (constant)'])
      expect(cross_references(deep_files).grep(%r{\Apacks/a/models/use\.rb})).to eq(['packs/a/models/use.rb:1 Deep::Leaf -> packs/c (constant)'])
    end

    it 'anchors a compact header under a top-level compact header regardless of file order' do
      early = base_files.merge(
        'packs/b/models/00/sub.rb' => "module Shop\n  class Other::Sub\n  end\nend\n",
        'packs/a/models/zz_use.rb' => "module Other\n  class Sub::Deep\n  end\nend\n"
      )
      late = base_files.merge(
        'packs/b/models/zz/sub.rb' => "module Shop\n  class Other::Sub\n  end\nend\n",
        'packs/a/models/00_use.rb' => "module Other\n  class Sub::Deep\n  end\nend\n"
      )

      expect(boundary_violations(early)).to include('packs/a/models/zz_use.rb:2: Other::Sub is private to packs/b (packs/b/models/00/sub.rb)')
      expect(boundary_violations(late)).to include('packs/a/models/00_use.rb:2: Other::Sub is private to packs/b (packs/b/models/zz/sub.rb)')
    end

    it 'converges anchored compact headers across multiple hops before seeding unanchored names' do
      base = package_set('a' => %w[c z], 'c' => [], 'z' => []).merge(
        'packs/z/public/01/extra.rb' => "module Root\n  module Mid\n    class Leaf::Extra\n    end\n  end\nend\n",
        'packs/z/public/02/leaf.rb' => "module Root\n  class Mid::Leaf\n  end\nend\n",
        'packs/z/public/root/mid.rb' => "module Root\n  module Mid\n  end\nend\n"
      )
      chained = base.merge('packs/a/models/use.rb' => "X = Root::Mid::Leaf::Extra\n")
      mixed = base.merge('packs/c/public/03/other.rb' => "module Mid\n  class Leaf::Other\n  end\nend\n", 'packs/a/models/use.rb' => "X = [Root::Mid::Leaf::Extra, Leaf::Other]\n")

      expect(cross_references(chained).grep(%r{\Apacks/a/models/use\.rb})).to eq(['packs/a/models/use.rb:1 Root::Mid::Leaf::Extra -> packs/z (constant)'])
      expect(cross_references(mixed).grep(%r{\Apacks/a/models/use\.rb})).to eq(
        ['packs/a/models/use.rb:1 Leaf::Other -> packs/c (constant)', 'packs/a/models/use.rb:1 Root::Mid::Leaf::Extra -> packs/z (constant)']
      )
    end

    it 'seeds every prefix of an unanchored multi-segment compact header' do
      files = base_files.merge(
        'packs/b/models/zz/gamma.rb' => "module Shop\n  class Alpha::Beta::Gamma\n  end\nend\n",
        'packs/a/models/00/delta.rb' => "module Alpha\n  class Beta::Delta\n  end\nend\n",
        'packs/b/models/use.rb' => "X = Alpha::Beta::Delta\n"
      )

      expect(cross_references(files)).to include('packs/b/models/use.rb:1 Alpha::Beta::Delta -> packs/a (constant)')
    end

    it 'marks inline RBS annotations in private files as non-API signatures' do
      files = base_files.merge('packs/b/models/internal.rb' => "class Internal\n  # @rbs () -> Secret\n  def call = nil\nend\n")
      rbs_refs = analyze_boundaries(files).references.select { |ref| ref.path == 'packs/b/models/internal.rb' && ref.kind == :rbs }

      expect(rbs_refs.map(&:api_signature)).to eq([false])
    end
  end
end
