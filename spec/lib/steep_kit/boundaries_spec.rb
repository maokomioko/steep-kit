RSpec.describe SteepKit::Boundaries do
  describe 'scopes' do
    it 'resolves bare names through every nested scope' do
      expect(refs("module Shop\n  class Mine\n    X = Thing\n  end\nend\n")).to include('packs/a/models/mine.rb:3 Shop::Thing -> packs/b (constant)')
    end

    it 'looks only at the compact header scope and the top level for a compact class' do
      expect(refs("class Shop::Mine\n  X = Thing\nend\n").grep(/Thing/)).to be_empty
    end

    it 'resolves bare top-level names inside a compact class' do
      expect(refs("class Shop::Mine\n  X = Widget\nend\n")).to include('packs/a/models/mine.rb:2 Widget -> packs/b (constant)')
    end

    it 'keeps a local nested definition from reaching the foreign constant of the same name' do
      expect(refs("class Mine\n  class Widget\n  end\n\n  X = Widget\nend\n")).to be_empty
    end

    it 'keeps a local value constant from reaching the foreign constant of the same name' do
      expect(refs("class Mine\n  Widget = 1\n  X = Widget\nend\n")).to be_empty
    end

    it 'anchors a compact header under a namespace another file defines' do
      expect(refs("module Shop\n  class Thing::Sub\n  end\nend\n")).to eq(
        ['packs/a/models/mine.rb:1 Shop -> packs/b (nesting)', 'packs/a/models/mine.rb:2 Shop::Thing -> packs/b (nesting)']
      )
    end

    it 'keeps an absolute name from resolving through a shadowing enclosing scope' do
      files = shop_files.merge('packs/b/public/models/shop/widget.rb' => "module Shop\n  class Widget\n  end\nend\n")

      expect(refs("module Shop\n  class Mine\n    X = ::Widget\n  end\nend\n", files:)).to include('packs/a/models/mine.rb:3 Widget -> packs/b (constant)')
      expect(refs("module Shop\n  class Mine\n    X = ::Widget\n  end\nend\n", files:).grep(/Shop::Widget/)).to be_empty
    end

    it 'resolves a superclass in the enclosing scope' do
      source = "module Shop\n  class Mine < Thing\n    class Thing\n    end\n  end\nend\n"

      expect(refs(source)).to include('packs/a/models/mine.rb:2 Shop::Thing -> packs/b (constant)')
    end

    it 'trims a written path from the right until an owner is found' do
      expect(refs("class Mine\n  X = Widget::STATUSES::ALL\nend\n")).to include('packs/a/models/mine.rb:2 Widget -> packs/b (constant)')
    end

    it 'treats Object:: and ::Object:: prefixes as top-level names' do
      source = "class Mine\n  A = Object::Widget\n  B = ::Object::Widget\nend\n"

      expect(refs(source)).to include('packs/a/models/mine.rb:2 Widget -> packs/b (constant)', 'packs/a/models/mine.rb:3 Widget -> packs/b (constant)')
    end

    it 'ignores constants no scanned file defines' do
      expect(refs("class Mine\n  X = [Set, JSON, Faraday::Error]\nend\n")).to be_empty
    end

    it 'sees through dynamic receivers without treating the call as a constant' do
      expect(refs("class Mine\n  X = foo::Bar\n  Y = Widget.new::Baz\nend\n")).to include('packs/a/models/mine.rb:3 Widget -> packs/b (constant)')
    end
  end

  describe 'definitions' do
    it 'treats reopening a foreign class as a reference' do
      expect(refs("class Widget\n  def extra; end\nend\n")).to include('packs/a/models/mine.rb:1 Widget -> packs/b (definition)')
    end

    it 'treats a compact header under a foreign namespace as a nesting reference to the namespace' do
      expect(refs("class Shop::Extra\nend\n")).to include('packs/a/models/mine.rb:1 Shop -> packs/b (nesting)')
    end

    it 'treats a nested module header holding only headers as a nesting reference to the foreign namespace' do
      expect(refs("module Shop\n  class Extra\n  end\nend\n")).to include('packs/a/models/mine.rb:1 Shop -> packs/b (nesting)')
    end

    it 'treats a two-level block header chain holding only headers as nesting' do
      source = "module Shop\n  module Thing\n    class Extra\n    end\n  end\nend\n"

      expect(refs(source)).to eq(['packs/a/models/mine.rb:1 Shop -> packs/b (nesting)', 'packs/a/models/mine.rb:2 Shop::Thing -> packs/b (nesting)'])
    end

    it 'treats an empty foreign header as a definition' do
      expect(refs("module Shop\nend\n")).to eq(['packs/a/models/mine.rb:1 Shop -> packs/b (definition)'])
    end

    it 'treats a foreign module holding several sibling headers as nesting' do
      source = "module Shop\n  class A\n  end\n  class B\n  end\nend\n"

      expect(refs(source)).to eq(['packs/a/models/mine.rb:1 Shop -> packs/b (nesting)'])
    end

    it 'treats a foreign class header holding only headers as nesting' do
      expect(refs("class Shop::Thing\n  class Extra\n  end\nend\n")).to include('packs/a/models/mine.rb:1 Shop::Thing -> packs/b (nesting)')
    end

    it 'treats a foreign class header whose body adds a method as a definition' do
      expect(refs("class Shop::Thing\n  def x; end\nend\n")).to include('packs/a/models/mine.rb:1 Shop::Thing -> packs/b (definition)')
    end

    it 'treats a foreign subclass header holding only headers as nesting' do
      expect(refs("class Shop::Thing < Object\n  class Extra\n  end\nend\n")).to include('packs/a/models/mine.rb:1 Shop::Thing -> packs/b (nesting)')
    end

    it 'treats a foreign subclass header whose body adds a method as a definition' do
      expect(refs("class Shop::Thing < Object\n  def x; end\nend\n")).to include('packs/a/models/mine.rb:1 Shop::Thing -> packs/b (definition)')
    end

    it 'treats the prefixes of a new subclass header as nesting' do
      expect(refs("class Shop::Thing::New < Object\nend\n")).to eq(
        ['packs/a/models/mine.rb:1 Shop -> packs/b (nesting)', 'packs/a/models/mine.rb:1 Shop::Thing -> packs/b (nesting)']
      )
    end

    it 'treats a parenthesised header as a definition' do
      expect(refs("module Shop\n  (class Extra; end)\nend\n")).to include('packs/a/models/mine.rb:1 Shop -> packs/b (definition)')
    end

    it 'treats a foreign header with a rescue clause as a definition' do
      expect(refs("module Shop\n  class Extra\n  end\nrescue\n  nil\nend\n")).to include('packs/a/models/mine.rb:1 Shop -> packs/b (definition)')
    end

    it 'treats a foreign header with an ensure clause as a definition' do
      expect(refs("module Shop\n  class Extra\n  end\nensure\n  nil\nend\n")).to include('packs/a/models/mine.rb:1 Shop -> packs/b (definition)')
    end

    [
      ['a method', "  def self.x; end\n"],
      ['a mixin call', "  include Comparable\n"],
      ['a constant write', "  EXTRA = 1\n"],
      ['a singleton class', "  class << self\n  end\n"],
      ['a header plus another statement', "  class Extra\n  end\n  private\n"],
      ['a begin block', "  begin\n    class Extra\n    end\n  end\n"]
    ].each do |label, body|
      it "treats a foreign header whose body adds #{label} as a definition" do
        expect(refs("module Shop\n#{body}end\n")).to include('packs/a/models/mine.rb:1 Shop -> packs/b (definition)')
      end
    end

    it 'judges each header on its own' do
      source = "module Shop\n  module Thing\n    def self.x; end\n  end\nend\n"

      expect(refs(source)).to eq(['packs/a/models/mine.rb:1 Shop -> packs/b (nesting)', 'packs/a/models/mine.rb:2 Shop::Thing -> packs/b (definition)'])
    end

    [
      "Shop::EXTRA = 1\n",
      "Shop::EXTRA ||= 2\n",
      "Shop::EXTRA += 1\n",
      "Shop::A, Shop::B = 1, 2\n",
      "Shop.const_set(:A, 1)\n",
      "Shop.remove_const(:A)\n"
    ].each do |source|
      it "keeps #{source.strip} a definition" do
        expect(refs(source)).to include('packs/a/models/mine.rb:1 Shop -> packs/b (definition)').and(satisfy { |found| found.none? { |line| line.end_with?('(nesting)') } })
      end
    end

    it 'does not treat defining a new nested class of a local namespace as a reference' do
      expect(refs("class Mine\n  class Helper\n  end\nend\n")).to be_empty
    end
  end

  describe 'ownership' do
    it 'picks the constant whose namespace matches the directory names' do
      files = base_files.merge('packs/b/public/models/other/report.rb' => "class Report\nend\n\nclass Other::Report\nend\n")

      expect(refs("class Mine\n  A = Other::Report\n  B = Report\nend\n", files:)).to eq(['packs/a/models/mine.rb:2 Other::Report -> packs/b (constant)'])
    end

    it 'ignores underscores and case when matching file names' do
      files = base_files.merge('packs/b/public/models/ical_feed.rb' => "class ICalFeed\nend\n")

      expect(refs("class Mine\n  X = ICalFeed\nend\n", files:)).to include('packs/a/models/mine.rb:2 ICalFeed -> packs/b (constant)')
    end

    it 'does not let a file under config own the constants it reopens' do
      files = base_files.merge('config/initializers/widget.rb' => "class Widget\nend\n")

      expect(refs("class Mine\n  X = Widget\nend\n", files:)).to include('packs/a/models/mine.rb:2 Widget -> packs/b (constant)')
    end

    it 'lets host directories own constants' do
      files = base_files.merge('lib/tool.rb' => "class Tool\nend\n")

      expect(refs("class Mine\n  X = Tool\nend\n", files:)).to include('packs/a/models/mine.rb:2 Tool -> . (constant)')
    end

    it 'does not resolve namespaces that no file is named after' do
      files = base_files.merge('packs/b/public/models/shop/thing.rb' => "module Shop\n  class Thing\n  end\nend\n")

      expect(refs("class Mine\n  X = Shop\nend\n", files:)).to be_empty
    end
  end

  describe 'strings and associations' do
    it 'reads class_name strings' do
      expect(refs("class Mine\n  has_many :things, class_name: 'Shop::Thing'\n  belongs_to :w, class_name: '::Widget'\nend\n"))
        .to include('packs/a/models/mine.rb:2 Shop::Thing -> packs/b (string)', 'packs/a/models/mine.rb:3 Widget -> packs/b (string)')
    end

    it 'reads a parenthesized constantize literal' do
      expect(refs("class Mine\n  X = ('Widget').constantize\nend\n")).to include('packs/a/models/mine.rb:2 Widget -> packs/b (string)')
    end

    it 'reads constantize and safe_constantize literals only' do
      source = "class Mine\n  A = 'Widget'.constantize\n  B = 'Widget'.safe_constantize\n  C = name.constantize\n  D = \"\#{x}\".constantize\nend\n"

      expect(refs(source).map { |line| line[/:\d+/] }).to eq(%w[:2 :3])
    end

    it 'infers classes from singular and plural associations' do
      source = "class Mine\n  belongs_to :widget\n  has_one :widget\n  has_many :widgets\n  has_and_belongs_to_many :widgets\nend\n"

      expect(refs(source).map { |line| line[/:\d+/] }).to eq(%w[:2 :3 :4 :5])
    end

    it 'does not infer a class when class_name is given or the association is polymorphic' do
      source = "class Mine\n  belongs_to :widget, class_name: 'Mine'\n  belongs_to :widget, polymorphic: true\n  self.belongs_to :widget\nend\n"

      expect(refs(source).map { |line| line[/:\d+/] }).to eq(%w[:4])
    end

    it 'does not treat associations called on a receiver as associations' do
      expect(refs("class Mine\n  other.belongs_to :widget\nend\n")).to be_empty
    end

    it 'is an error to meet an association when ActiveSupport cannot be loaded' do
      allow(SteepKit::Boundaries::Associations).to receive(:new).and_wrap_original do |original, **options|
        original.call(**options).tap { |associations| allow(associations).to receive(:require).and_raise(LoadError) }
      end
      analysis = analyze_boundaries(base_files.merge('packs/a/models/mine.rb' => "class Mine\n  belongs_to :widget\nend\n"))

      expect(analysis.errors).to eq(['ActiveSupport is not available, so association class names cannot be inferred (add activesupport to the bundle)'])
    end

    it 'loads the configured inflections file before inferring' do
      files = base_files.merge('config/inflections.rb' => "ActiveSupport::Inflector.inflections(:en) { |inflect| inflect.irregular 'quibble', 'quibblez' }\n")
      files['packs/b/public/models/quibble.rb'] = "class Quibble\nend\n"
      config = "#{boundaries_config}  inflections: config/inflections.rb\n"

      expect(refs("class Mine\n  has_many :quibblez\nend\n", files:, config:)).to eq(['packs/a/models/mine.rb:2 Quibble -> packs/b (association)'])
    end
  end

  describe 'templates and tasks' do
    it 'finds references in plain and block-form ERB at their template lines' do
      template = "<p>x</p>\n<%= Widget.name %>\n<%= form_with model: Widget.new do |f| %>\n  <%= f.text_field :x %>\n<% end %>\n"

      expect(refs(template, path: 'app/views/a.html.erb', files: base_files)).to eq(
        ['app/views/a.html.erb:2 Widget -> packs/b (constant)', 'app/views/a.html.erb:3 Widget -> packs/b (constant)']
      )
    end

    it 'ignores ERB comment tags and literal tag markers' do
      template = "<%# Widget %>\n<%% Widget %%>\n<%- if true -%>\n<%= 1 %>\n<% end %>\n"

      expect(refs(template, path: 'app/views/a.html.erb', files: base_files)).to be_empty
    end

    it 'finds a reference after a comment that closes a tag' do
      template = "<% x = 1 # note %> <%= Widget %>\n"

      expect(refs(template, path: 'app/views/a.html.erb', files: base_files)).to eq(['app/views/a.html.erb:1 Widget -> packs/b (constant)'])
    end

    it 'scans .rake files' do
      source = "task :x do\n  Widget.new\nend\n"

      expect(refs(source, path: 'packs/a/tasks/x.rake', files: base_files)).to eq(['packs/a/tasks/x.rake:2 Widget -> packs/b (constant)'])
    end
  end

  describe '.analyze' do
    it 'exposes resolved references with packages, owner path and publicness' do
      analysis = analyze_boundaries(base_files.merge('packs/a/models/mine.rb' => "class Mine\n  A = Widget\n  B = Secret\nend\n"))
      widget, secret = analysis.references.select(&:cross_package?)

      expect(widget).to have_attributes(constant: 'Widget', from: 'packs/a', to: 'packs/b', owner_path: 'packs/b/public/models/widget.rb', public?: true)
      expect(secret).to have_attributes(constant: 'Secret', public?: false)
      expect(analysis.packages.names).to eq(%w[packs/a packs/b])
    end

    it 'requires the boundaries section' do
      with_fixture({}, "signature_paths: [app]\n") do |root|
        expect { described_class.analyze(SteepKit::Config.load(root:)) }.to raise_error(SteepKit::Error, /boundaries is not configured/)
      end
    end
  end
end
