RSpec.describe SteepKit::Boundaries::Walker do
  describe 'constant writes' do
    it 'defines the constant with &&= and with an operator write' do
      expect(refs("class Mine\n  Widget &&= 1\n  X = Widget\nend\n")).to be_empty
      expect(refs("class Mine\n  Widget += 1\n  X = Widget\nend\n")).to be_empty
    end

    it 'reads the value of a constant path write' do
      expect(refs("class Mine\nend\nMine::LIMIT = Widget\n")).to eq(['packs/a/models/mine.rb:3 Widget -> packs/b (constant)'])
    end

    %w[||= &&= +=].each do |operator|
      it "treats a constant path #{operator} write as a definition" do
        expect(refs("Shop::Thing #{operator} 1\n")).to include('packs/a/models/mine.rb:1 Shop::Thing -> packs/b (definition)')
      end
    end

    it 'treats a constant path in a multiple assignment as a definition' do
      expect(refs("Shop::Thing, Y = 1, 2\n")).to include('packs/a/models/mine.rb:1 Shop::Thing -> packs/b (definition)')
    end

    it 'visits the dynamic part of a class header path' do
      expect(refs("class Widget.ns::Inner\nend\n")).to eq(['packs/a/models/mine.rb:1 Widget -> packs/b (constant)'])
    end

    it 'visits the dynamic part of a constant path write' do
      expect(refs("Widget.ns::X = 1\n")).to eq(['packs/a/models/mine.rb:1 Widget -> packs/b (constant)'])
    end

    it 'reads a constant used as a hash key' do
      expect(refs("X = { Widget => 1 }\n")).to eq(['packs/a/models/mine.rb:1 Widget -> packs/b (constant)'])
    end
  end

  describe 'Object prefixes' do
    it 'keeps a bare Object as a reference' do
      files = base_files.merge('packs/b/models/object.rb' => "class Object\nend\n")

      expect(refs("X = Object\n", files:)).to eq(['packs/a/models/mine.rb:1 Object -> packs/b (constant)'])
    end

    it 'strips repeated Object:: prefixes' do
      expect(refs("X = Object::Object::Widget\n")).to eq(['packs/a/models/mine.rb:1 Widget -> packs/b (constant)'])
    end

    it 'reads a name under Object:: as absolute' do
      files = shop_files.merge('packs/b/public/models/shop/widget.rb' => "module Shop\n  class Widget\n  end\nend\n")
      source = "module Shop\n  class Mine\n    X = Object::Widget\n  end\nend\n"

      expect(refs(source, files:).grep(/Widget/)).to eq(['packs/a/models/mine.rb:3 Widget -> packs/b (constant)'])
    end
  end

  describe 'class name strings' do
    it 'reads only class_name options as class names' do
      expect(refs("X = { label: 'Widget' }\n")).to be_empty
    end

    it 'reads only constantize calls as class names' do
      expect(refs("X = 'Widget'.freeze\n")).to be_empty
    end

    it 'reads a parenthesised literal only when it is the single statement' do
      expect(refs("X = (\"Widget\"; 1).constantize\n")).to be_empty
    end

    it 'survives an empty parenthesised receiver' do
      expect(refs("X = ().constantize\n")).to be_empty
    end

    it 'rejects strings that are not class names' do
      expect(refs("X = 'Widget::foo'.constantize\nY = 'Widget::'.constantize\n")).to be_empty
    end

    it 'accepts names of one, two and three segments, one letter included' do
      sub = "module Shop\n  class Thing\n    class Sub\n    end\n  end\nend\n"
      files = shop_files.merge('packs/b/public/models/a.rb' => "class A\nend\n", 'packs/b/public/models/shop/thing/sub.rb' => sub)
      source = "X = 'A'.constantize\nY = 'Widget'.constantize\nZ = 'Shop::Thing::Sub'.constantize\n"

      expect(refs(source, files:)).to eq(
        ['packs/a/models/mine.rb:1 A -> packs/b (string)', 'packs/a/models/mine.rb:2 Widget -> packs/b (string)', 'packs/a/models/mine.rb:3 Shop::Thing::Sub -> packs/b (string)']
      )
    end

    it 'reads a leading :: as absolute' do
      files = shop_files.merge('packs/b/public/models/shop/widget.rb' => "module Shop\n  class Widget\n  end\nend\n")
      source = "module Shop\n  class Mine\n    X = '::Widget'.constantize\n  end\nend\n"

      expect(refs(source, files:).grep(/Widget/)).to eq(['packs/a/models/mine.rb:3 Widget -> packs/b (string)'])
    end
  end

  describe 'associations' do
    it 'infers a class only for association macros' do
      expect(refs("class Mine\n  validates :widget, presence: true\n  scope :widgets, -> {}\nend\n")).to be_empty
    end

    it 'infers a class for polymorphic: false' do
      expect(refs("class Mine\n  belongs_to :widget, polymorphic: false\nend\n")).to eq(['packs/a/models/mine.rb:2 Widget -> packs/b (association)'])
    end

    it 'reads an explicit hash of options' do
      expect(refs("class Mine\n  belongs_to :widget, { class_name: 'Shop::Thing' }\nend\n")).to eq(['packs/a/models/mine.rb:2 Shop::Thing -> packs/b (string)'])
    end

    it 'infers a class when unrelated options are given' do
      expect(refs("class Mine\n  has_many :widgets, dependent: :destroy\nend\n")).to eq(['packs/a/models/mine.rb:2 Widget -> packs/b (association)'])
    end

    it 'survives a splat in the options' do
      expect(refs("class Mine\n  has_many :widgets, **OPTS\nend\n")).to eq(['packs/a/models/mine.rb:2 Widget -> packs/b (association)'])
    end

    it 'survives a first argument that is not a symbol' do
      expect(refs("class Mine\n  has_many some_names\n  belongs_to Widget\nend\n")).to eq(['packs/a/models/mine.rb:3 Widget -> packs/b (constant)'])
    end

    it 'infers a through association from its name, and class_name: replaces the inference' do
      files = base_files.merge('packs/b/models/owner.rb' => "class Owner\nend\n")
      through = "class Mine\n  has_many :owners, through: :links, source: :invoice\nend\n"
      renamed = "class Mine\n  has_many :owners, through: :links, source: :invoice, class_name: 'Widget'\nend\n"

      expect(refs(through, files:)).to eq(['packs/a/models/mine.rb:2 Owner -> packs/b (association)'])
      expect(refs(renamed, files:)).to eq(['packs/a/models/mine.rb:2 Widget -> packs/b (string)'])
    end

    it 'camelizes belongs_to without singularizing' do
      files = base_files.merge('packs/b/public/models/canvas.rb' => "class Canvas\nend\n")

      expect(refs("class Mine\n  belongs_to :canvas\nend\n", files:)).to eq(['packs/a/models/mine.rb:2 Canvas -> packs/b (association)'])
    end

    it 'reports missing ActiveSupport once for several associations' do
      allow(SteepKit::Boundaries::Associations).to receive(:new).and_wrap_original do |original, **options|
        original.call(**options).tap { |associations| allow(associations).to receive(:require).and_raise(LoadError) }
      end
      analysis = analyze_boundaries(base_files.merge('packs/a/models/mine.rb' => "class Mine\n  belongs_to :widget\n  has_many :secrets\nend\n"))

      expect(analysis.errors.size).to eq(1)
    end

    it 'reports an inflections file with a syntax error' do
      files = base_files.merge('etc/inflections.rb' => "def (\n", 'packs/a/models/mine.rb' => "class Mine\n  belongs_to :widget\nend\n")

      expect(boundary_errors(files, config: boundaries_config_with("  inflections: etc/inflections.rb\n")))
        .to match([%r{\Aboundaries.inflections etc/inflections.rb failed to load: SyntaxError}])
    end

    it 'reports an inflections file that raises' do
      files = base_files.merge('etc/inflections.rb' => "raise 'boom'\n", 'packs/a/models/mine.rb' => "class Mine\n  belongs_to :widget\nend\n")

      expect(boundary_errors(files, config: boundaries_config_with("  inflections: etc/inflections.rb\n")))
        .to eq(['boundaries.inflections etc/inflections.rb failed to load: RuntimeError: boom'])
    end
  end
end
