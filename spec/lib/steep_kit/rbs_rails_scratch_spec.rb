require 'active_support/core_ext/string/inflections'
require 'steep_kit/rbs_rails_scratch'

RSpec.describe SteepKit::RbsRailsScratch do
  let(:root) { Pathname(Dir.mktmpdir) }
  let(:stdout) { StringIO.new }
  let(:config_class) { Struct.new(:env_name, :name, :configuration_hash) { def database = configuration_hash[:database] } }
  let(:primary) { config_class.new('development', 'primary', { adapter: 'postgresql', database: 'app_development', host: '/tmp' }) }
  let(:column) { Struct.new(:type, :array) }
  let(:header) { "# resolve-type-names: false\n\n" }

  let(:base_class) do
    Class.new do
      attr_reader :established

      def initialize(primary, models)
        @primary = primary
        @models = models
        @established = []
      end

      def connection_db_config = @established.last || @primary
      def establish_connection(config) = @established << config
      def descendants = @models
    end
  end
  let(:base) { base_class.new(primary, models) }

  let(:database_tasks) do
    Class.new do
      attr_reader :calls

      def initialize = @calls = []
      def schema_dump_path(config, format) = "db/#{config.name}_#{format}.#{format == :sql ? 'sql' : 'rb'}"
      def purge(config) = @calls << [:purge, config]
      def load_schema(config, format, file) = @calls << [:load_schema, config, format, file]

      def with_temporary_connection(config)
        @calls << [:temporary, config]
        yield
      end
    end.new
  end

  let(:application) do
    Class.new do
      attr_reader :eager_loaded

      def eager_load! = @eager_loaded = true
    end.new
  end

  let(:generator) do
    Class.new do
      attr_reader :writes

      def initialize(root, header)
        @root = root
        @header = header
        @writes = []
      end

      def signature_root = @root.join('sig/rbs_rails')
      def ignored?(klass) = klass.name == 'Ignored'
      def generatable?(klass) = !klass.abstract_class? && klass.table_exists?
      def path_helpers_rbs = "#{@header}interface ::_RbsRailsPathHelpers\nend\n"

      def model_rbs(klass)
        "#{@header}class ::#{klass.name} < ::ApplicationRecord\n  def cities: () -> ::String?\n  def cities=: (::String?) -> ::String?\nend\n"
      end

      def write(path, content)
        return if path.file? && path.read == content

        @writes << path.relative_path_from(signature_root).to_s
        path.dirname.mkpath
        path.write(content)
      end
    end.new(root, header)
  end

  let(:models) do
    [build_model('Order'), build_model('Customer'), build_model('Ignored', table: RuntimeError.new('probed')), build_model('Abstract', abstract: true, table: false)]
  end

  after { FileUtils.remove_entry(root) if root.exist? }

  def build_model(name, abstract: false, table: true)
    columns = { 'cities' => column.new(:string, true) }
    model = Object.new

    model.define_singleton_method(:name) { name }
    model.define_singleton_method(:attribute_types) { {} }
    model.define_singleton_method(:columns_hash) { columns }
    model.define_singleton_method(:abstract_class?) { abstract }
    model.define_singleton_method(:table_exists?) { table.is_a?(Exception) ? raise(table) : table }
    model
  end

  def regen(only: nil, base: self.base, schema_format: :ruby, settings: SteepKit::Settings::RbsRails.default)
    runtime = described_class::Runtime.new(application:, base:, database_tasks:, hash_config: config_class, schema_format:)
    described_class.new(root:, only:, stdout:, runtime:, generator:, settings:).call
  end

  def generated_files
    root.join('sig/rbs_rails/app/models').children.map { |file| file.basename.to_s }
  end

  def signature(relative)
    root.join('sig/rbs_rails', relative)
  end

  describe '#call' do
    it 'loads :ruby or :sql schema into the purged scratch database and post-processes models' do
      regen(schema_format: :sql, settings: SteepKit::Settings::RbsRails.parse(scratch_suffix: '_sig', pure_nilable_readers: false))

      scratch = database_tasks.calls.first.last
      expect(scratch.to_a).to eq(['development', 'primary_sig', { adapter: 'postgresql', database: 'app_development_sig', host: '/tmp' }])
      expect(database_tasks.calls).to eq([[:purge, scratch], [:temporary, scratch], [:load_schema, scratch, :sql, 'db/primary_sql.sql']])
      expect(generated_files).to contain_exactly('order.rbs', 'customer.rbs')
      expect(signature('app/models/order.rbs').read).to include('def cities: () -> ::Array[::String]?')
      expect(signature('app/models/order.rbs').read).not_to include('%a{pure}')
    end

    it 'limits targeted runs without removing stale files and removes stale generated files on full runs' do
      signature('app/models/gone.rbs').tap { |file| file.dirname.mkpath }.write("#{header}class ::Gone\nend\n")
      signature('handwritten.rbs').write("class ::Order\nend\n")

      regen(only: ['Customer'])
      expect(signature('app/models/gone.rbs')).to exist

      regen(base: base_class.new(primary, models))
      expect(signature('app/models/gone.rbs')).not_to exist
      expect(signature('handwritten.rbs')).to exist
    end

    it 'skips path_helpers on targeted runs and removes moved signatures without touching stubs' do
      moved = "#{header}class ::Customer < ::ApplicationRecord\n  module ::Customer::GeneratedAttributeMethods\n  end\nend\n"
      other = "#{header}class ::Order < ::ApplicationRecord\nend\nclass ::Customer < ::ApplicationRecord\nend\n"
      signature('old/customer.rbs').tap { |file| file.dirname.mkpath }.write(moved)
      signature('app/models/order.rbs').tap { |file| file.dirname.mkpath }.write(other)

      regen(only: ['Customer'])

      expect(signature('path_helpers.rbs')).not_to exist
      expect(signature('old/customer.rbs')).not_to exist
      expect(signature('app/models/order.rbs')).to exist
    end

    it 'supports non-Rails ActiveRecord apps via load_schema: false and path_helpers: false' do
      runtime = described_class::Runtime.new(base:, schema_format: :ruby)
      settings = SteepKit::Settings::RbsRails.parse(path_helpers: false)

      described_class.new(root:, stdout:, runtime:, generator:, settings:, load_schema: false).call

      expect(database_tasks.calls).to be_empty
      expect(signature('path_helpers.rbs')).not_to exist
      expect(generated_files).to contain_exactly('order.rbs', 'customer.rbs')
    end

    it 'refuses unknown, ignored, abstract, tableless, or unreadable models before writing' do
      expect { regen(only: ['Missing']) }.to raise_error(SteepKit::Error, /no model to generate named Missing/)
      expect { regen(only: ['Ignored']) }.to raise_error(SteepKit::Error, /named Ignored/)
      expect { regen(only: ['Abstract']) }.to raise_error(SteepKit::Error, /named Abstract/)

      tableless = base_class.new(primary, [build_model('Tableless', table: false)])
      expect { regen(base: tableless) }.to raise_error(SteepKit::Error, /no table for Tableless/)
      expect(root.join('sig/rbs_rails')).not_to exist
    end
  end
end
