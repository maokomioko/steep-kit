RSpec.describe SteepKit::Boundaries::PublicApi do
  let(:public_leaks) do
    <<~RUBY
      # @rbs module-self: Secret
      module Exposed
        # @rbs (Secret s) -> void
        def initialize(s) = nil

        # @rbs () -> Secret
        def call = nil

        # @rbs () -> Secret
        def self.build = nil

        attr_reader :item #: Secret
        EXPORTED = nil #: Secret

        class_methods do
          # @rbs () -> Secret
          def from_concern = nil
        end
      end
    RUBY
  end

  let(:allowed_internals) do
    <<~RUBY
      class Exposed
        # @rbs @repo: Secret
        private_class_method :new

        # @rbs (Secret s) -> void
        def initialize(s)
          x = s #: Secret
          foo(x) #[Secret]
        end

        # @rbs () -> Widget
        def call = Secret.new #: Secret

        # @rbs () -> Secret
        private def inline_priv = nil

        # @rbs () -> Secret
        def post_priv = nil
        private :post_priv

        # @rbs () -> Secret
        def self.secret_factory = nil
        private_class_method :secret_factory

        attr_reader :hidden_attr #: Secret
        private :hidden_attr

        HIDDEN = nil #: Secret
        private_constant :HIDDEN

        class HiddenClass
          # @rbs () -> Secret
          def run = nil
        end
        private_constant :HiddenClass

        scope :active, -> do
          load #: Secret
        end
        PROC = -> do
          load #: Secret
        end

        private

        # @rbs () -> Secret
        def under_private = nil

        attr_reader :priv_attr #: Secret
      end
    RUBY
  end

  it 'flags private package types appearing in public inline RBS API signatures' do
    files = base_files.merge('packs/b/public/models/exposed.rb' => public_leaks)

    expect(boundary_violations(files)).to eq(
      [
        'packs/b/public/models/exposed.rb:1: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:3: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:6: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:9: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:12: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:13: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:16: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API'
      ]
    )
  end

  it 'allows private types in ivars, method/block bodies, private methods/attrs, and private_constant' do
    files = base_files.merge('packs/b/public/models/exposed.rb' => allowed_internals)

    expect(boundary_violations(files)).to eq([])
  end

  it 'honors class << self private :new and private class_methods' do
    source = [
      'class Exposed', '  class << self', '    private :new', '    private', '    # @rbs () -> Secret', '    def helper = nil', '  end',
      '  # @rbs (Secret s) -> void', '  def initialize(s) = nil', '  class_methods do', '    private', '    # @rbs () -> Secret', '    def hidden = nil', '  end', 'end'
    ].join("\n")

    expect(boundary_violations(base_files.merge('packs/b/public/models/exposed.rb' => source))).to eq([])
  end

  it 'allows public signatures referencing public types and private files referencing private types' do
    files = base_files.merge(
      'packs/b/public/models/exposed.rb' => "class Exposed\n  # @rbs () -> Widget\n  def call = nil\nend\n",
      'packs/b/models/internal.rb' => "class Internal\n  # @rbs () -> Secret\n  def call = nil\nend\n"
    )

    expect(boundary_violations(files)).to eq([])
  end

  it 'handles wrapped modifiers, protected visibility, public_class_method, mixed attrs, and upper bounds' do
    source = <<~RUBY
      class Exposed < Widget
        # @rbs () -> Secret
        private_class_method def self.hidden = nil
        private attr_reader :only_priv #: Secret
        protected attr_reader :prot_attr #: Secret
        # @rbs () -> Secret
        protected def prot_method = nil
        private_class_method :new
        public_class_method :new
        # @rbs (Secret s) -> void
        def initialize(s) = nil
        attr_reader :pub, :priv #: Secret
        private :priv
        # @rbs [T < Secret] (T) -> T
        def generic(x) = x
      end
    RUBY

    expect(boundary_violations(base_files.merge('packs/b/public/models/exposed.rb' => source))).to eq(
      [
        'packs/b/public/models/exposed.rb:10: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:12: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:14: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API'
      ]
    )
  end

  it 'treats multi-line method bodies, normal blocks, and class << self without :new as internal' do
    source = <<~RUBY
      class Exposed
        private_class_method :new
        class << self
          def util = nil
        end
        # @rbs (Secret s) -> void
        def initialize(s) = nil
        def with_parens(x)
          y = x #: Secret
        end
        def no_parens x
          y = x #: Secret
        end
        def bare
          y = nil #: Secret
        end
        def empty_parens()
          y = nil #: Secret
        end
        configure do
          load #: Secret
        end
        other.class_methods do
          load #: Secret
        end
        class_methods(:ignored)
        private_constant
      end
    RUBY

    expect(boundary_violations(base_files.merge('packs/b/public/models/exposed.rb' => source))).to eq([])
  end

  it 'flags public annotations before private members, on multi-line superclasses, dynamic attrs, and non-modifiers' do
    source = <<~RUBY
      class Exposed <
        Widget #[Secret]
        private def ok = nil
        # @rbs () -> Secret
        def leak_before_priv = nil
        private def ok2 = nil
        EXPORTED = nil #: Secret
        helper :EXPORTED
        attr_reader(*FIELDS) #: Secret
        class Other::Sub
          # @rbs () -> Secret
          def call = nil
        end
        private_constant :Sub
        class << other
          private :new
        end
        # @rbs (Secret s) -> void
        def initialize(s) = nil
        other.private
        # @rbs () -> Secret
        def shared = nil
        private
        def self.shared = nil
      end
    RUBY

    expect(boundary_violations(base_files.merge('packs/b/public/models/exposed.rb' => source))).to eq(
      [
        'packs/b/public/models/exposed.rb:2: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:4: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:7: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:9: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:11: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:18: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API',
        'packs/b/public/models/exposed.rb:21: Secret is private to packs/b (packs/b/models/secret.rb) and cannot appear in its public API'
      ]
    )
  end
end
