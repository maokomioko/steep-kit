require 'steep_kit/rbs_rails_postprocess'

RSpec.describe SteepKit::RbsRailsPostprocess do
  let(:plain_time_type) do
    Class.new do
      def rbs_type = '::App::PlainTime'
    end.new
  end

  let(:column_type) { Object.new }
  let(:column) { Struct.new(:type, :array) }

  def build_model(name, attribute_types = {}, columns: {})
    model = Object.new
    model.define_singleton_method(:name) { name }
    model.define_singleton_method(:attribute_types) { attribute_types }
    model.define_singleton_method(:columns_hash) { columns }
    model
  end

  def run_pass(rbs, model: build_model('Example'), **options)
    result = described_class.new(model, **options).call(rbs)
    rerun = described_class.new(model, **options).call(result.rbs)

    [result, rerun]
  end

  describe '#call' do
    let(:reader_rbs) do
      <<~RBS
        class ::Example < ::ApplicationRecord
          def completed_at: () -> ::ActiveSupport::TimeWithZone?
          def completed_at=: (::ActiveSupport::TimeWithZone?) -> ::ActiveSupport::TimeWithZone?
          def completed_at_was: () -> ::ActiveSupport::TimeWithZone?
          def profile: () -> ::Profile?
          def profile=: (::Profile?) -> ::Profile?
          def reload_profile: () -> ::Profile?
        end
      RBS
    end

    let(:schedule_model) { build_model('Schedule', { 'local_time' => plain_time_type, 'title' => column_type }) }
    let(:schedule_rbs) do
      <<~RBS
        class ::Schedule < ::ApplicationRecord
          def local_time: () -> ::Time?
          def local_time=: (::Time?) -> ::Time?
          def local_time?: () -> bool
          def title: () -> ::String?
        end
      RBS
    end

    let(:location_model) do
      build_model('Location', {}, columns: { 'cities' => column.new(:string, true), 'meta' => column.new(:jsonb, true), 'name' => column.new(:string, false) })
    end
    let(:location_rbs) do
      <<~RBS
        class ::Location < ::ApplicationRecord
          def cities: () -> ::String?
          def cities=: (::String?) -> ::String?
          def cities_changed?: (?from: ::String?, ?to: ::String?) -> bool
          def meta: () -> untyped
          def name: () -> ::String
        end
      RBS
    end

    let(:sti_rbs) do
      <<~RBS
        class ::GuestConversation < ::Conversation
          def self.not_pending: () -> ::GuestConversation::ActiveRecord_Relation
          def self.not_pending: () -> ::GuestConversation::ActiveRecord_Relation
          module ::GuestConversation::GeneratedRelationMethods
            def not_pending: () -> ::GuestConversation::ActiveRecord_Relation
            def not_pending: () -> ::GuestConversation::ActiveRecord_Relation
          end
        end
      RBS
    end

    let(:sti_child_model) do
      parent = build_model('Conversation')
      parent.define_singleton_method(:abstract_class?) { false }
      build_model('GuestConversation').tap { |child| child.define_singleton_method(:superclass) { parent } }
    end

    let(:multiline_rbs) do
      <<~RBS
        class ::Item < ::ApplicationRecord
          module ::Item::GeneratedAttributeMethods
            def active: () -> bool
          end
          def self.dup_fn: () -> ::Integer
                         | (::String) -> ::Integer
          def self.dup_fn: () -> ::Integer
                         | (::String) -> ::Integer
          module ::Item::GeneratedRelationMethods
          end
        end
      RBS
    end

    it 'marks nilable readers with a writer sibling pure, skipping derived readers, and can be disabled' do
      result, rerun = run_pass(reader_rbs)
      expect(result.annotated).to eq(2)
      expect(result.rbs).to include("  %a{pure}\n  def completed_at:", "  %a{pure}\n  def profile:")
      expect(result.rbs).not_to include("%a{pure}\n  def completed_at_was:", "%a{pure}\n  def reload_profile:")
      expect(rerun).to have_attributes(rbs: result.rbs, annotated: 0)

      disabled, = run_pass(reader_rbs, pure_nilable_readers: false)
      expect(disabled.annotated).to eq(0)
      expect(disabled.rbs).not_to include('%a{pure}')
    end

    it 'rewrites custom #rbs_type attributes and PostgreSQL array columns idempotently' do
      custom, custom_rerun = run_pass(schedule_rbs, model: schedule_model)
      expect(custom.rewritten).to eq(2)
      expect(custom.rbs).to include("%a{pure}\n  def local_time: () -> ::App::PlainTime?", 'def local_time=: (::App::PlainTime?) -> ::App::PlainTime?')
      expect(custom_rerun).to have_attributes(rbs: custom.rbs, rewritten: 0)

      arrays, array_rerun = run_pass(location_rbs, model: location_model)
      expect(arrays.rewritten).to eq(2)
      expect(arrays.rbs).to include("%a{pure}\n  def cities: () -> ::Array[::String]?", 'def cities=: (::Array[::String]?) -> ::Array[::String]?')
      expect(arrays.rbs).to include('def cities_changed?: (?from: ::String?', 'def meta: () -> untyped')
      expect(array_rerun).to have_attributes(rbs: arrays.rbs, rewritten: 0)
    end

    it 'replaces union #rbs_type once and fails loudly on malformed accessor lines' do
      union = Class.new { def rbs_type = '::String | ::Symbol' }.new
      result, rerun = run_pass("class ::Kinded\n  def kind: () -> ::String?\n  def kind=: (::String?) -> ::String?\nend\n",
                               model: build_model('Kinded', { 'kind' => union })
                              )
      expect(result.rbs).to include("%a{pure}\n  def kind: () -> (::String | ::Symbol)?")
      expect(rerun.rewritten).to eq(0)

      expect { run_pass("class ::Odd\n  def at: whatever\nend\n", model: build_model('Odd', { 'at' => plain_time_type })) }
        .to raise_error(SteepKit::Error, /Odd accessor .* is not a method type/)
    end

    it 'emits missing concern scopes, inherits STI relation methods, and deduplicates repeated defs' do
      scopes = [SteepKit::RbsRailsScopes::ScopeDef.new(name: :live, parameters: [%i[opt at]])]
      result, rerun = run_pass(sti_rbs, model: sti_child_model, scopes:)

      expect(result.rbs).to include(
        'def self.live: (?untyped at) -> ::GuestConversation::ActiveRecord_Relation',
        'def live: (?untyped at) -> ::GuestConversation::ActiveRecord_Relation',
        'include ::Conversation::GeneratedRelationMethods'
      )
      expect(result.rbs.scan('def self.not_pending:').size).to eq(1)
      expect(rerun.rbs).to eq(result.rbs)
    end

    it 'scopes relation checks to GeneratedRelationMethods and drops duplicate multi-line overloads' do
      scopes = [SteepKit::RbsRailsScopes::ScopeDef.new(name: :active, parameters: [])]
      result, = run_pass(multiline_rbs, model: build_model('Item'), scopes:)

      expect(result.rbs).to include("module ::Item::GeneratedRelationMethods\n    def active: () -> ::Item::ActiveRecord_Relation")
      expect(result.rbs.scan('def self.dup_fn:').size).to eq(1)
      expect(result.rbs.scan('| (::String) -> ::Integer').size).to eq(1)
    end
  end
end
