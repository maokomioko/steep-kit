require 'steep'
require 'steep_kit/signature_index'

RSpec.describe SteepKit::SignatureIndex do
  let(:loaded_environment) { RBS::Environment.from_loader(RBS::EnvironmentLoader.new) }
  let(:environment) { loaded_environment.resolve_type_names }
  let(:service) do
    builder = RBS::DefinitionBuilder.new(env: environment)
    status = Steep::Services::SignatureService::LoadedStatus.new(builder:, files: {}, implicitly_returns_nil: false)
    Steep::Services::SignatureService.new(status:, implicitly_returns_nil: false)
  end

  before do
    described_class.install!
    add_signature(loaded_environment, 'first.rbs', "module Shop\n  class Item\n  end\n  TOKEN: String\n  type label = String\nend\n$state: String\n")
    add_signature(loaded_environment, 'second.rbs', "class Shop::Item\n  def name: () -> String\nend\nclass Alias = Shop::Item\nOTHER: Integer\n")
    add_inline(loaded_environment, 'third.rb', "module Shop\n  class Other\n    LIMIT = 1 #: ::Integer\n  end\nend\n")
  end

  def add_signature(environment, path, content)
    buffer = RBS::Buffer.new(name: Pathname(path), content:)
    _, directives, declarations = RBS::Parser.parse_signature(buffer)

    environment.add_source(RBS::Source::RBS.new(buffer, directives, declarations))
  end

  def add_inline(environment, path, content)
    buffer = RBS::Buffer.new(name: Pathname(path), content:)
    prism = Prism.parse(content)
    parsed = RBS::InlineParser.parse(buffer, prism)

    environment.add_source(RBS::Source::Ruby.new(buffer, prism, parsed.declarations, parsed.diagnostics))
  end

  def native_lookup(method, paths, environment)
    original = service.method(method)
    original = original.super_method while original.owner == described_class::ServicePatch
    original.call(paths:, env: environment)
  end

  %i[type_names const_decls global_decls].each do |method|
    describe "##{method}" do
      it 'matches upstream ordering, reopenings, missing files, and Pathname/String distinctions' do
        [%w[first.rbs], %w[third.rb second.rbs], %w[second.rbs first.rbs third.rb], %w[missing.rbs], []].each do |files|
          paths = files.to_set { |file| Pathname(file) }
          expect(service.public_send(method, paths:, env: environment).to_a).to eq(native_lookup(method, paths, environment).to_a)
        end

        mixed = Set['first.rbs', Pathname('third.rb')]
        expect(service.public_send(method, paths: mixed, env: environment).to_a).to eq(native_lookup(method, mixed, environment).to_a)
      end
    end
  end

  describe '#steep_kit_signature_index' do
    it 'avoids rescanning declarations on repeated lookups' do
      allow(environment).to receive(:constant_decls).and_call_original
      3.times { service.const_decls(paths: Set[Pathname('third.rb')], env: environment) }

      expect(environment).to have_received(:constant_decls).once
    end

    it 'invalidates on dup/add and drops deleted declarations on unload' do
      index_before = environment.steep_kit_signature_index
      copy = environment.dup
      add_signature(copy, 'added.rbs', "class Added\nend\n")
      replacement = environment.unload([Pathname('third.rb')])

      expect(copy.steep_kit_signature_index).not_to equal(index_before)
      expect(service.type_names(paths: Set[Pathname('added.rbs')], env: environment)).to be_empty
      expect(service.type_names(paths: Set[Pathname('added.rbs')], env: copy).map(&:to_s)).to eq(['Added'])
      expect(service.type_names(paths: Set[Pathname('third.rb')], env: replacement)).to be_empty
      expect(service.type_names(paths: Set[Pathname('third.rb')], env: environment)).not_to be_empty
    end
  end
end
