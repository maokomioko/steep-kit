require 'steep'
require 'weakref'
require 'steep_kit/source_cache'

RSpec.describe SteepKit::SourceCache do
  include_context 'with a steep-kit fixture'

  let(:files) { { 'app/example.rb' => source } }
  let(:path) { Pathname('app/example.rb') }
  let(:signature_path) { Pathname('sig/example.rbs') }
  let(:source) do
    <<~RUBY
      class Example
        # @type method call: () -> String
        def call
          123.to_s
        end
      end
    RUBY
  end
  let(:project) do
    project = Steep::Project.new(steepfile_path: root.join('Steepfile'))
    Steep::Project::DSL.parse(project, "target :app do\n  disable_collection\n  signature 'sig'\n  check 'app'\nend")
    project
  end
  let(:service) { Steep::Services::TypeCheckService.new(project:) }
  let(:target) { project.targets.first }
  let(:cached) { service.source_files.fetch(path) }
  let(:initial_changes) do
    {
      signature_path => [Steep::Services::ContentChange.string("class Example\n  def call: () -> String\nend\n")],
      path => [Steep::Services::ContentChange.string(source)]
    }
  end

  before do
    described_class.install!
    service.update(changes: initial_changes)
  end

  def native_file
    signature = service.signature_services.fetch(target.name)
    service.type_check_file(target:, path:, text: source, subtyping: signature.current_subtyping) { signature.latest_constant_resolver }
  end

  describe '#typecheck_source' do
    it 'preserves diagnostics, stats, navigation, and hover without retaining the completed typing' do
      expected_stats = Steep::Services::StatsCalculator.new(service:).calc_stats(target, file: native_file).as_json
      diagnostics = service.typecheck_source(path:, target:)
      navigation = Steep::Services::GotoService.new(type_check: service, assignment: Steep::Services::PathAssignment.all)
      method_name = Steep::InstanceMethodName.new(type_name: RBS::TypeName.parse('::Example'), method_name: :call)
      hover = Steep::Services::HoverProvider::Ruby.new(service:).content_for(target:, path:, line: 4, column: 10)

      expect(cached.typing).to be_a(described_class::Summary)
      expect(cached.diagnostics).to eq(diagnostics)
      expect(Steep::Services::StatsCalculator.new(service:).calc_stats(target, file: cached).as_json).to eq(expected_stats)
      expect(navigation.method_locations(method_name, in_ruby: true, in_rbs: false, locations: []).map { |_, loc| loc.source }).to eq(['call'])
      expect(hover.method_call.return_type.to_s).to eq('::String')
    end

    it 'releases old environments after signature updates while keeping cached diagnostics' do
      error_source = source.sub('123.to_s', '123')
      service.update(changes: { path => [Steep::Services::ContentChange.string(error_source)] })
      service.typecheck_source(path:, target:)
      environment_before = WeakRef.new(service.signature_services.fetch(target.name).latest_env)

      service.update(changes: { signature_path => [Steep::Services::ContentChange.string("class Example\n  def call: () -> Integer\nend\n")] })
      GC.start

      expect(environment_before).not_to be_weakref_alive
      expect(cached.diagnostics).to contain_exactly(an_instance_of(Steep::Diagnostic::Ruby::MethodBodyTypeMismatch))
    end

    it 'discards the source index in CLI check mode while keeping stats' do
      previous = ENV.fetch(described_class::MODE_ENV, nil)
      ENV[described_class::MODE_ENV] = 'check'
      service.typecheck_source(path:, target:)

      expect(cached.typing.source_index).to be_nil
      expect(cached.typing.stats(target, path).as_json[:typed_calls]).to eq(1)
    ensure
      ENV[described_class::MODE_ENV] = previous
    end
  end
end
