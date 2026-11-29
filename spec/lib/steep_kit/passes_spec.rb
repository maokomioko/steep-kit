RSpec.describe SteepKit::Passes do
  def run_pass(pass, source, others = {})
    with_fixture({ 'app/example.rb' => source, **others }) do |root|
      analyses = SteepKit::SourceFiles.new(root:).analyses(['app'])
      pass.call(analyses.find { |analysis| analysis.path == 'app/example.rb' }, SteepKit::Project.new(analyses))
    end
  end

  def rendered(contribution)
    SteepKit::RbsBuilder.write(
      [SteepKit::RbsBuilder.nest(contribution.segments, contribution.members, super_class: contribution.super_class)]
    )
  end

  describe '.enabled' do
    it 'enables data_structs and aliases by default, keeping attr_json opt-in' do
      expect(described_class.enabled.map(&:class)).to eq([described_class::DataStructs, described_class::Aliases])
      expect(described_class.enabled(SteepKit::Settings::Projections.parse(attr_json: true, aliases: false)).map(&:class))
        .to eq([described_class::AttrJson, described_class::DataStructs])
    end
  end

  describe SteepKit::Passes::AttrJson do
    let(:string_attribute_source) { "class Settings\n  attr_json :name, :string\nend\n" }
    let(:boolean_default_source) { "class Settings\n  attr_json :flag, :boolean, default: false\nend\n" }
    let(:array_attribute_source) { "class Settings\n  attr_json :tags, :string, array: true\nend\n" }
    let(:untyped_attributes_source) { "class Settings\n  attr_json :extra, SomeType.new\n  attr_json :mystery, :jsonb\nend\n" }
    let(:custom_writer_source) do
      <<~RUBY
        class Settings
          attr_json :custom, :string

          def custom=(value)
            super(value.to_s.strip)
          end
        end
      RUBY
    end
    let(:to_type_source) do
      <<~RUBY
        class Settings
          attr_json :link, Article::Link.to_type
          attr_json :items, Cart::Item.to_type, array: true, default: -> { [] }
        end
      RUBY
    end

    it 'projects nilable reader and writer for a plain typed attribute' do
      contributions = run_pass(described_class.new, string_attribute_source)

      expect(rendered(contributions.first)).to include('def name: () -> ::String?', 'def name=: (::String? value) -> ::String?')
    end

    it 'maps AttrJson::Model to_type expressions to the value-object type' do
      rbs = rendered(run_pass(described_class.new, to_type_source).first)

      expect(rbs).to include(
        'def link: () -> Article::Link?',
        'def items: () -> ::Array[Cart::Item]',
        'def items=: (::Array[Cart::Item]? value) -> ::Array[Cart::Item]?'
      )
    end

    it 'projects a non-nilable reader and a predicate for booleans with a default' do
      contributions = run_pass(described_class.new, boolean_default_source)

      expect(rendered(contributions.first)).to include('def flag: () -> bool', 'def flag=: (bool? value) -> bool?', 'def flag?: () -> bool')
    end

    it 'wraps the element type in Array for array attributes, which default to []' do
      contributions = run_pass(described_class.new, array_attribute_source)

      expect(rendered(contributions.first)).to include(
        "def tags: () -> ::Array[::String]\n",
        'def tags=: (::Array[::String]? value) -> ::Array[::String]?'
      )
    end

    it 'keeps an array reader nilable when its default is nil' do
      contributions = run_pass(described_class.new, array_attribute_source.sub('array: true', 'array: true, default: nil'))

      expect(rendered(contributions.first)).to include('def tags: () -> ::Array[::String]?')
    end

    it 'projects no predicate for booleans of an AttrJson::Model, which defines none' do
      rbs = rendered(run_pass(described_class.new, <<~RUBY).first)
        class Line
          include AttrJson::Model

          attr_json :flag, :boolean, default: false
        end
      RUBY

      expect(rbs).to include('def flag: () -> bool', 'def flag=: (bool? value) -> bool?')
      expect(rbs).not_to include('def flag?')
    end

    it 'falls back to untyped for unknown and expression types' do
      contributions = run_pass(described_class.new, untyped_attributes_source)

      expect(rendered(contributions.first)).to include(
        'def extra: () -> untyped', 'def extra=: (untyped value) -> untyped', 'def mystery: () -> untyped'
      )
    end

    it 'suppresses the projected writer when the class defines one explicitly, including in reopenings' do
      rbs = rendered(run_pass(described_class.new, custom_writer_source).first)
      expect(rbs).to include('def custom: () -> ::String?')
      expect(rbs).not_to include('def custom=')

      split = rendered(run_pass(described_class.new, custom_writer_source.sub(/\n  def custom=.*?end\n/m, "\n"),
                                'app/settings/custom.rb' => "class Settings\n  def custom=(value)\n  end\nend\n").first)
      expect(split).to include('def custom: () -> ::String?')
      expect(split).not_to include('def custom=')
    end
  end

  describe SteepKit::Passes::Aliases do
    let(:alias_source) do
      <<~RUBY
        module Billing
          class Invoice
            # @rbs () -> ::Numeric
            def gross_amount = 1

            alias total gross_amount
            alias_method :tax_amount, :vat_amount
            alias_method :dynamic, name_from_call

            # @rbs skip -- delegated target
            alias unresolvable delegated

            class << self
              alias build new
            end
          end
        end
      RUBY
    end

    let(:redefined_alias_source) do
      <<~RUBY
        class Foo
          alias_method :to_s, :name
          alias display name

          # @rbs () -> ::String
          def to_s = name
        end

        # @rbs skip
        class Legacy
          alias foo bar
        end
      RUBY
    end

    it 'projects class-body alias and alias_method statements, skipping dynamic, skipped, and singleton aliases' do
      contributions = run_pass(described_class.new, alias_source)

      expect(contributions.size).to eq(1)
      rbs = rendered(contributions.first)
      expect(rbs).to start_with("module Billing\n  class Invoice\n")
      expect(rbs).to include('alias total gross_amount', 'alias tax_amount vat_amount')
      expect(rbs).not_to include('dynamic', 'build', 'unresolvable')
    end

    it 'leaves out aliases redefined with an explicit def and everything under a skipped class' do
      contributions = run_pass(described_class.new, redefined_alias_source)

      expect(contributions.size).to eq(1)
      rbs = rendered(contributions.first)
      expect(rbs).to include('alias display name')
      expect(rbs).not_to include('to_s', 'Legacy')
    end

    it 'leaves out an alias whose new name a reopening in another file defines' do
      contributions = run_pass(described_class.new, "class Foo\n  alias display name\nend\n",
                               'app/foo/display.rb' => "class Foo\n  # @rbs () -> ::String\n  def display = ''\nend\n")

      expect(contributions).to be_empty
    end
  end

  describe SteepKit::Passes::DataStructs do
    let(:data_define_source) { "module Pricing\n  Estimate = Data.define(:amount, :currency)\nend\n" }
    let(:struct_with_splat_source) do
      <<~RUBY
        class Report
          FIELDS = %i[alpha beta].freeze

          Row = Struct.new(*FIELDS, :gamma) do
            def label
            end
          end
        end
      RUBY
    end
    let(:inherited_struct_source) do
      <<~RUBY
        class Report
          FIELDS = %i[alpha beta].freeze

          class Row < Struct.new(*FIELDS, :gamma)
            # @rbs (alpha: ::String, beta: ::Integer, ?gamma: ::Symbol?) -> void
            def initialize(alpha:, beta:, gamma: nil) = super

            # @rbs () -> ::String
            def label = alpha
          end
        end
      RUBY
    end
    let(:reopened_initialize_source) do
      <<~RUBY
        module Pricing
          Estimate = Data.define(:amount, :currency)

          class Estimate
            # @rbs (amount: ::BigDecimal, ?currency: ::String?) -> void
            def initialize(amount:, currency: nil) = super
          end
        end
      RUBY
    end
    let(:splat_scopes_source) do
      <<~RUBY
        MEMBERS = %i[amount].freeze

        class Money < Data.define(*MEMBERS)
        end

        module Top
          FIELDS = %i[a b].freeze

          class Outer
          end

          class Outer::Inner < Struct.new(*FIELDS)
          end

          class Mid
            Leaf = Data.define(*FIELDS, *::MEMBERS)
          end

          class Other < Struct.new(*Top::FIELDS)
          end
        end
      RUBY
    end
    let(:skipped_sources) do
      <<~RUBY
        class Report
          # @rbs skip
          class Row < Struct.new(:alpha)
            def label = alpha
          end
        end

        # @rbs skip
        class Legacy
          Old = Struct.new(:a)
        end
      RUBY
    end

    it 'projects Data.define constants as Data subclasses with readers and permissive new' do
      contributions = run_pass(described_class.new, data_define_source)

      expect(contributions.size).to eq(1)
      rbs = rendered(contributions.first)
      expect(rbs).to start_with("module Pricing\n  class Estimate < ::Data\n")
      expect(rbs).to include(
        'attr_reader amount: untyped', 'attr_reader currency: untyped',
        'def self.new: (*untyped) -> instance', '| (**untyped) -> instance'
      )
    end

    it 'resolves splatted symbol-array constants and projects no do-block def' do
      rbs = rendered(run_pass(described_class.new, struct_with_splat_source).first)

      expect(rbs).to start_with("class Report\n  class Row < ::Struct[untyped]\n")
      expect(rbs).to include('attr_accessor alpha: untyped', 'attr_accessor beta: untyped', 'attr_accessor gamma: untyped')
      expect(rbs).not_to include('label')
    end

    it 'projects a value class declared by inheritance with types from its initialize' do
      rbs = rendered(run_pass(described_class.new, inherited_struct_source).first)

      expect(rbs).to start_with("class Report\n  class Row\n")
      expect(rbs).to include('attr_accessor alpha: ::String', 'attr_accessor gamma: ::Symbol?', 'def self.new: (alpha: ::String, beta: ::Integer, ?gamma: ::Symbol?) -> instance')
      expect(rbs).not_to include('def label')
    end

    it 'reads a typed initialize from a native reopening in the same or another file' do
      rbs = rendered(run_pass(described_class.new, reopened_initialize_source).first)
      expect(rbs).to include('attr_reader amount: ::BigDecimal', 'attr_reader currency: ::String?')

      split = rendered(run_pass(described_class.new, data_define_source,
                                'app/pricing/estimate.rb' => <<~RUBY).first)
                                  module Pricing
                                    class Estimate
                                      # @rbs (amount: ::BigDecimal, ?currency: ::String?) -> void
                                      def initialize(amount:, currency: nil) = super

                                      # @rbs () -> ::String
                                      def currency = super.to_s
                                    end
                                  end
                                RUBY
      expect(split).to include('attr_reader amount: ::BigDecimal', 'def self.new: (amount: ::BigDecimal, ?currency: ::String?) -> instance')
      expect(split).not_to include('attr_reader currency')
    end

    it 'does not project members or self.new over explicit definitions' do
      source = <<~RUBY
        class Point < Data.define(:x, :y)
          # @rbs (::Integer x, ::Integer y) -> Point
          def self.new(x, y) = super(x:, y:)

          # @rbs () -> ::Integer
          def x = super.to_i
        end
      RUBY
      rbs = rendered(run_pass(described_class.new, source).first)

      expect(rbs).to include('attr_reader y: untyped')
      expect(rbs).not_to include('attr_reader x', 'def self.new')
    end

    it 'projects nothing for a value class under `# @rbs skip`' do
      expect(run_pass(described_class.new, skipped_sources)).to be_empty
    end

    it 'resolves splatted member constants lexically across scopes' do
      contributions = run_pass(described_class.new, splat_scopes_source)
      members = contributions.to_h do |contribution|
        [contribution.segments.map(&:name).join('::'), contribution.members.grep(RBS::AST::Members::Attribute).map { |member| member.name.to_s }]
      end

      expect(members).to eq(
        'Money' => %w[amount], 'Top::Outer::Inner' => %w[a b], 'Top::Mid::Leaf' => %w[a b amount], 'Top::Other' => %w[a b]
      )
    end

    it 'falls back to untyped readers and permissive new for an untyped-function initialize' do
      source = "module Pricing\n  class Estimate < Data.define(:amount)\n    # @rbs (?) -> void\n    def initialize(...) = super\n  end\nend\n"
      rbs = rendered(run_pass(described_class.new, source).first)

      expect(rbs).to include('attr_reader amount: untyped', 'def self.new: (*untyped) -> instance')
      expect(rbs).not_to include('def initialize')
    end
  end
end
