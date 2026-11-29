RSpec.describe SteepKit::ConstantLiteralInference do
  def constant_types(source)
    result = RBS::InlineParser.parse(RBS::Buffer.new(name: 'example.rb', content: source), Prism.parse(source))
    result.declarations.first.members.grep(RBS::AST::Ruby::Declarations::ConstantDecl).to_h do |decl|
      [decl.constant_name.to_s, decl.type.to_s]
    end
  end

  let(:referencing_source) do
    <<~RUBY
      module Currencies
        EUR = 'EUR'.freeze
        USD = 'USD'.freeze
        ALLOWED = [EUR, USD].freeze
        DEFAULT = EUR
        ABSOLUTE = ::Currencies::EUR
        Alt::CODE = 'x'
        VIA_PATH = Alt::CODE
        LIMIT = External::MAX
        ANNOTATED = compute_rate #: ::Integer
        DERIVED = ANNOTATED
        LOOP_A = LOOP_B
        LOOP_B = LOOP_A
      end
    RUBY
  end

  let(:seeded_source) do
    <<~RUBY
      module Billing
        class Plan
        end

        RELATIVE = [Plan.new] #: Array[Plan]
        FROM_RELATIVE = RELATIVE
        ABSOLUTE = [Plan.new] #: ::Array[::Billing::Plan]
        FROM_ABSOLUTE = [ABSOLUTE]
        TODO = compute #: # TODO
        FROM_TODO = TODO
        NOTED = compute #: ::String # display name
        FROM_NOTED = NOTED
      end
    RUBY
  end

  describe '#type' do
    it 'infers composite literal constants, keeps computed untyped, and lets #: win' do
      types = constant_types(<<~RUBY)
        module Example
          FOO = { 'a' => %w[b c] }.freeze
          BAR = COMPUTED.things
          BAZ = [1, 2] #: ::Array[::Numeric]
          RANGE = (3000..3999)
          STATUSES = { draft: 'draft', cancelled: 'canceled' }.freeze
        end
      RUBY

      expect(types).to eq(
        'FOO' => '::Hash[::String, ::Array[::String]]',
        'BAR' => 'untyped',
        'BAZ' => '::Array[::Numeric]',
        'RANGE' => '::Range[::Integer]',
        'STATUSES' => '{ draft: ::String, cancelled: ::String }'
      )
    end

    it 'resolves sibling constant references, annotation-seeded chains, and stays safe on cycles' do
      expect(constant_types(referencing_source)).to include(
        'ALLOWED' => '::Array[::String]',
        'DEFAULT' => '::String',
        'ABSOLUTE' => '::String',
        'VIA_PATH' => '::String',
        'LIMIT' => 'untyped',
        'DERIVED' => '::Integer',
        'LOOP_A' => 'untyped',
        'LOOP_B' => 'untyped'
      )
    end

    it 'seeds references only from complete annotations naming absolute types' do
      expect(constant_types(seeded_source)).to include(
        'FROM_RELATIVE' => 'untyped', 'FROM_ABSOLUTE' => '::Array[::Array[::Billing::Plan]]',
        'TODO' => 'untyped', 'FROM_TODO' => 'untyped', 'NOTED' => '::String', 'FROM_NOTED' => '::String'
      )
    end

    it 'can be disabled via steep.literal_constants' do
      with_fixture do |root|
        SteepKit::Config.install(SteepKit::Config.new(root:, signature_paths: ['app'], steep: { literal_constants: false }))

        expect(constant_types("module M\n  STATUSES = { a: 1 }.freeze\nend\n")).to eq('STATUSES' => 'untyped')
      end
    end

    it 'parenthesizes a seeded proc before making it optional and handles absolute writes and invalid bytes' do
      hooks = constant_types("module Hooks\n  HOOK = build #: ^(::Integer) -> ::String\n  HOOKS = [HOOK, nil]\nend\n")
      expect(hooks.fetch('HOOKS')).to eq('::Array[(^(::Integer) -> ::String)?]')

      abs = constant_types("module Outer\n  ::TOP = { a: 1 }\n  ALIAS = ::TOP\nend\n")
      expect(abs.fetch('ALIAS')).to eq('{ a: ::Integer }')

      invalid = "module Limits\n  MAX = 10\n  def self.label\n    x = 1 # caf\xE9\n  end\nend\n".b.force_encoding(Encoding::UTF_8)
      expect(constant_types(invalid)).to eq('MAX' => '::Integer')
    end
  end
end
