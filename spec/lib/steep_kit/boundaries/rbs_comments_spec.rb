RSpec.describe SteepKit::Boundaries::RbsComments do
  let(:annotated_source) do
    <<~RUBY
      class Mine
        # @rbs @repo: Secret
        attr_reader :item #: Secret
        # @rbs [T < Secret] (T x, Widget y) -> ::HostBase
        def call(x, y)
          z = x #: Secret
          foo(z) #[Secret]
        end
      end
    RUBY
  end

  it 'checks method signatures, attributes, ivars, assertions, and type applications' do
    expect(boundary_violations(base_files.merge('packs/a/models/mine.rb' => annotated_source))).to eq(
      [
        'packs/a/models/mine.rb:2: Secret is private to packs/b (packs/b/models/secret.rb)',
        'packs/a/models/mine.rb:3: Secret is private to packs/b (packs/b/models/secret.rb)',
        'packs/a/models/mine.rb:4: HostBase belongs to the host, which packages cannot reference',
        'packs/a/models/mine.rb:4: Secret is private to packs/b (packs/b/models/secret.rb)',
        'packs/a/models/mine.rb:6: Secret is private to packs/b (packs/b/models/secret.rb)',
        'packs/a/models/mine.rb:7: Secret is private to packs/b (packs/b/models/secret.rb)'
      ]
    )
  end

  it 'checks module-self, param/return/splat/block, colon signatures, and namespaced aliases' do
    source = "# @rbs module-self: HostBase\nmodule Mine\n  # @rbs x: Secret\n  # @rbs return: Shop::my_alias\n  def a(x) = x\n  #: (Secret) -> Widget\n  def b(x) = x\nend\n"

    expect(refs(source)).to include(
      'packs/a/models/mine.rb:1 HostBase -> . (rbs)',
      'packs/a/models/mine.rb:3 Secret -> packs/b (rbs)',
      'packs/a/models/mine.rb:4 Shop -> packs/b (rbs)',
      'packs/a/models/mine.rb:6 Secret -> packs/b (rbs)',
      'packs/a/models/mine.rb:6 Widget -> packs/b (rbs)'
    )
  end

  it 'resolves inline RBS types using lexical scope, enclosing superclass scope, and compact anchoring' do
    source = "module Shop\n  class Mine < Base #[Thing]\n    # @rbs () -> ::Widget\n    def a = nil\n  end\nend\n"

    expect(refs(source)).to include('packs/a/models/mine.rb:2 Shop::Thing -> packs/b (rbs)', 'packs/a/models/mine.rb:3 Widget -> packs/b (rbs)')
  end

  it 'ignores RDoc #:nodoc:, # @rbs skip, and generic variables, and recovers adjacent trailing comments' do
    source = "class Mine #:nodoc:\n  # @rbs skip\n  attr_reader :a #: Secret\n                 # @rbs [T] (T) -> Widget\n  def call(x) = x\nend\n"
    extracted = described_class.extract('mine.rb', source, Prism.parse(source).comments)

    expect(extracted.map { |ref| ref[:names] }).to eq([['Secret'], ['Widget']])
    expect(refs(source)).to eq(
      ['packs/a/models/mine.rb:3 Secret -> packs/b (rbs)', 'packs/a/models/mine.rb:4 Widget -> packs/b (rbs)']
    )
  end

  it 'normalizes Object:: prefixes, handles interfaces, invalid UTF-8, and per-line comment offsets' do
    source = "# note\n# @rbs (Object::Secret, Object::Object::Widget, Object, Shop::_It, _Top) -> void\ndef call; end\n"
    extracted = described_class.extract('mine.rb', source, Prism.parse(source).comments)

    expect(extracted.map { |ref| [ref[:names], ref[:absolute], ref[:offset]] }).to eq(
      [
        [['Secret'], true, source.byteindex('# @rbs')],
        [['Widget'], true, source.byteindex('# @rbs')],
        [['Object'], false, source.byteindex('# @rbs')],
        [['Shop'], false, source.byteindex('# @rbs')]
      ]
    )
    bad = "# \xFF\n#: Secret\n".dup.force_encoding(Encoding::UTF_8)
    expect(described_class.extract('bad.rb', bad, Prism.parse(bad).comments)).to eq([])
    expect(described_class.extract('bad.rb', bad.b, Prism.parse(bad.b).comments)).to eq([])
  end
end
