RSpec.describe SteepKit::Check do
  let(:action_source) { FixtureHelper::ACTION_SOURCE }
  let(:broken_source) { "class Example\n  # @rbs (broken ->\n  def call(name)\n  end\nend\n" }

  def run_check(files, generate_first: false, config: FixtureHelper::DEFAULT_CONFIG)
    with_fixture(files, config) do |root|
      loaded = SteepKit::Config.load(root:)
      if generate_first
        project = SteepKit::Project.new(SteepKit::SourceFiles.new(root:).analyses(loaded.signature_paths))
        SteepKit::ProjectTypes.new(config: loaded).call(project:)
      end

      stdout = StringIO.new
      stderr = StringIO.new
      status = described_class.new(config: loaded, stdout:, stderr:).run
      [status, stdout.string, stderr.string]
    end
  end

  describe '#run' do
    it 'checks annotations, record keys, and projection freshness' do
      status, stdout, stderr = run_check({ 'app/actions/create.rb' => action_source }, generate_first: true)

      expect(status).to eq(0)
      expect(stdout).to include('all inline annotations are within the native grammar', 'all record-constant keys resolve', 'sig/projected: up to date')
      expect(stderr).to be_empty
    end

    context 'when check stages are disabled in config' do
      let(:disabled_config) do
        "signature_paths: [app]\nchecks:\n  lint_shadowed_types: false\n  lint_constant_access: false\n  projected_freshness: false\n"
      end
      let(:disabled_files) do
        {
          'app/actions/create.rb' => "class Create\n  S = { a: 1 }.freeze\n  def call = S[:missing]\nend\n",
          'sig/projected/stale.rbs' => "class Stale\nend\n"
        }
      end

      it 'skips the disabled stages' do
        status, stdout, stderr = run_check(disabled_files, config: disabled_config)

        expect(status).to eq(0)
        expect(stdout).to include('all inline annotations are within the native grammar')
        expect(stdout).not_to include('shadowed', 'record-constant', 'sig/projected')
        expect(stderr).to be_empty
      end
    end

    context 'with a boundaries section' do
      let(:boundary_config) { "#{boundaries_config}checks:\n  lint_inline: false\n  lint_shadowed_types: false\n  lint_constant_access: false\n  projected_freshness: false\n" }
      let(:violating) { base_files.merge('packs/a/package.yml' => "dependencies: []\n", 'packs/a/x.rb' => "Widget\n") }

      it 'runs the boundary stage even when no source stage is enabled' do
        status, stdout, stderr = run_check(base_files, config: boundary_config)

        expect(status).to eq(0)
        expect(stdout).to include('lint-boundaries: 0 cross-package references')
        expect(stderr).to be_empty
      end

      it 'stops the gate before the source stages when boundaries are violated' do
        status, stdout, stderr = run_check(violating, config: boundaries_config)

        expect(status).to eq(1)
        expect(stderr).to include('lint-boundaries: 1 violation(s):')
        expect(stdout).not_to include('inline annotations')
      end

      it 'skips the stage with checks.lint_boundaries: false' do
        status, stdout, = run_check(violating, config: "#{boundary_config}  lint_boundaries: false\n")

        expect(status).to eq(0)
        expect(stdout).not_to include('lint-boundaries')
      end
    end

    it 'fails on shadowed inline type names before record-constant checks' do
      status, stdout, stderr = run_check(
        {
          'app/core/string.rb' => "module Core\n  module String\n  end\nend\n",
          'app/core/create.rb' => "module Core\n  class Create\n    # @rbs (String text) -> void\n    def call(text) = nil\n  end\nend\n"
        }
      )

      expect(status).to eq(1)
      expect(stderr).to include('lint-shadowed-types: 1 shadowed type name(s):', '`String` resolves to Core::String')
      expect(stdout).not_to include('record-constant')
    end

    it 'fails on unknown record-constant keys before the freshness check' do
      status, stdout, stderr = run_check(
        {
          'app/actions/create.rb' => "class Create\n  STATUSES = { open: 'open' }.freeze\n  def call = STATUSES.fetch(:opened)\nend\n"
        },
        generate_first: true
      )

      expect(status).to eq(1)
      expect(stderr).to include('lint-constant-access: 1 violation(s):', ':opened is not a key of Create::STATUSES')
      expect(stdout).not_to include('sig/projected')
    end

    it 'fails on stale projected signatures with a regenerate hint' do
      status, _, stderr = run_check(
        {
          'app/actions/create.rb' => action_source,
          'sig/projected/app/actions/create.rbs' => "class Create\n  alias call! call\nend\n"
        }
      )

      expect(status).to eq(1)
      expect(stderr).to include('Generated RBS output is stale:', 'run `steep-kit generate`')
    end

    it 'stops at lint failures without running later stages' do
      status, stdout, stderr = run_check({ 'app/example.rb' => broken_source })

      expect(status).to eq(1)
      expect(stderr).to include('lint-inline: 1 diagnostic(s):')
      expect(stdout).not_to include('sig/projected')
    end

    it 'checks emit_path freshness automatically when configured' do
      config = "signature_paths: [app]\nemit_path: sig/app.rbs\n"
      files = { 'app/demo.rb' => "class Demo\n  # @rbs () -> ::String\n  def name = 'ok'\nend\n" }
      status, _, stderr = run_check(files, config:)

      expect(status).to eq(1)
      expect(stderr).to include('emit: sig/app.rbs is stale')
    end
  end
end
