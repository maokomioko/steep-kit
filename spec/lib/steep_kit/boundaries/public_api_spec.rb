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

        scope :active, -> { load #: Secret }
        PROC = -> { load #: Secret }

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
end
