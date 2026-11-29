RSpec.describe SteepKit::SourceAnalysis do
  def with_analysis(source)
    with_fixture('app/example.rb' => source) { |root| yield described_class.new(root:, path: 'app/example.rb') }
  end

  let(:native_source) do
    <<~RUBY
      class Example
        # @rbs (name: String) -> String
        def call(name:)
          name
        end
      end
    RUBY
  end

  let(:declared_kinds_source) do
    <<~RUBY
      # @rbs skip
      class Legacy
      end

      module Shop
        Item = Data.define(:name)

        class ::Settings
        end
      end

      class Shop::Order::Line
      end
    RUBY
  end

  describe '#rbs_source' do
    it 'loads annotated methods into the native RBS environment' do
      with_analysis(native_source) do |analysis|
        environment = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
        environment.add_source(analysis.rbs_source)
        builder = RBS::DefinitionBuilder.new(env: environment.resolve_type_names)
        definition = builder.build_instance(RBS::TypeName.parse('::Example'))

        expect(definition.methods.fetch(:call).method_types.map(&:to_s)).to eq(['(name: ::String) -> ::String'])
      end
    end
  end

  describe '#inline' do
    it 'tolerates a non-constant superclass, parses multibyte sources, and raises on syntax errors' do
      with_analysis("base = Class.new\nclass Example < base\nend\n") { |analysis| expect { analysis.inline }.not_to raise_error }
      with_analysis("module Example\n  LABEL = '日本語'\n  # @rbs (String v) -> String\n  def call(v) = v\nend\n") do |analysis|
        expect(analysis.inline.diagnostics).to be_empty
      end
      with_analysis("class Example\n  # @rbs (broken ->\n  def call(name)\n  end\nend\n") do |analysis|
        expect { analysis.inline }.to raise_error(SteepKit::SourceError, /inline RBS:/)
      end
    end

    it 'reads Data.define and Struct.new superclasses without diagnostics and suppresses projected value-class constants' do
      with_analysis("class Estimate < Data.define(:amount)\nend\nclass Row < Struct.new(:key).freeze\nend\n") do |analysis|
        expect(analysis.inline.diagnostics).to be_empty
        supers = analysis.inline.declarations.map { |decl| [decl.super_class.type_name.to_s, decl.super_class.type_args.map(&:to_s)] }
        expect(supers).to eq([['::Data', []], ['::Struct', ['untyped']]])
      end

      with_analysis("Top = Data.define(:a)\nmodule Pricing\n  Estimate = Data.define(:amount).freeze\n  LIMIT = 3\nend\n") do |analysis|
        top, pricing = analysis.inline.declarations
        expect(top.constant_name.name).to eq(:Top)
        expect(pricing.members.map { |member| member.constant_name.name }).to eq([:LIMIT])
      end
    end
  end

  describe '#declared_kinds' do
    it 'lists classes, modules, and projected value classes, skipped ones included' do
      with_analysis(declared_kinds_source) do |analysis|
        expect(analysis.declared_kinds).to eq(
          [['Legacy', :class], ['Shop', :module], ['Shop::Item', :class], ['Settings', :class], ['Shop::Order::Line', :class]]
        )
      end
    end
  end

  describe '#inline_result on mid-edit and alias-skip sources' do
    it 'parses a trailing `::` in a call receiver without crashing' do
      with_analysis("module M\n  X = Foo::.new(:x)\nend\nclass P < Foo::.new(:x)\nend\n") do |analysis|
        allow(analysis).to receive(:prism).and_return(Prism.parse(analysis.source))

        expect(analysis.inline_result.declarations.map(&:class)).to eq(
          [RBS::AST::Ruby::Declarations::ModuleDecl, RBS::AST::Ruby::Declarations::ClassDecl]
        )
      end
    end

    it 'consumes `# @rbs skip` above class-body aliases and keeps other unused skips reported' do
      source = "class Example\n  # @rbs skip\n  alias shown hidden\n  # @rbs skip\n  @count = 0\nend\n"
      with_analysis(source) do |analysis|
        expect(analysis.inline_result.diagnostics.map { |d| [d.class.name.split('::').last, d.location.start_line] })
          .to eq([['UnusedInlineAnnotation', 4]])
      end
    end
  end

  describe 'parser patches' do
    it 'override methods upstream RBS still defines' do
      patched = %i[parse_super_class parse_constant_declaration visit_call_node].map do |name|
        method = RBS::InlineParser::Parser.instance_method(name)
        method = method.super_method while method&.owner&.name&.start_with?('SteepKit::')
        method&.owner
      end

      expect(patched).to all(eq(RBS::InlineParser::Parser))
    end
  end

  describe '#prism and #source' do
    it 'raises on unparsable Ruby, invalid UTF-8 comments, and root-escaping paths' do
      with_analysis("class Example\n") do |analysis|
        2.times { expect { analysis.prism_namespaces }.to raise_error(SteepKit::SourceError, /parse error: line/) }
      end

      with_analysis("LIMIT = 1\n# caf\xE9\n".b) do |analysis|
        expect { analysis.prism }.to raise_error(SteepKit::SourceError, %r{app/example.rb: comment on line 2 is not valid UTF-8})
      end

      Dir.mktmpdir do |dir|
        expect { described_class.new(root: dir, path: '../outside.rb').source }.to raise_error(SteepKit::SourceError, /escapes the project root/)
      end
    end
  end
end
