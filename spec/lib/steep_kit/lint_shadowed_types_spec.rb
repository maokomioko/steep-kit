RSpec.describe SteepKit::LintShadowedTypes do
  def run_lint(files, signature_kinds: {})
    with_fixture(files) do |root|
      stdout = StringIO.new
      stderr = StringIO.new
      analyses = SteepKit::SourceFiles.new(root:).analyses(['app'])
      status = described_class.new(signature_kinds:, stdout:, stderr:).run(analyses)
      [status, stdout.string, stderr.string]
    end
  end

  it 'flags relative inline type names shadowed by an enclosing namespace when a top-level constant exists' do
    status, _, stderr = run_lint(
      {
        'app/core/string.rb' => "module Core\n  module String\n  end\nend\n",
        'app/core/formatter.rb' => <<~RUBY
          module Core
            class Formatter
              # @rbs (String text) -> ::String
              def format(text) = text
            end
          end
        RUBY
      }
    )

    expect(status).to eq(1)
    expect(stderr).to include(
      'lint-shadowed-types: 1 shadowed type name(s):',
      'app/core/formatter.rb:4: [ShadowedTypeName] `String` resolves to Core::String — anchor it as ::String'
    )
  end

  it 'passes anchored names and nested types without a top-level collision' do
    status, stdout, stderr = run_lint(
      {
        'app/core/string.rb' => "module Core\n  module String\n  end\n  class LocalOnly\n  end\nend\n",
        'app/core/formatter.rb' => <<~RUBY
          module Core
            class Formatter
              # @rbs (::String text, LocalOnly local) -> ::String
              def format(text, local) = text
            end
          end
        RUBY
      }
    )

    expect(status).to eq(0)
    expect(stdout).to include('no shadowed inline type names')
    expect(stderr).to be_empty
  end

  it 'detects shadowing caused by implicit compact-path parent namespaces' do
    status, _, stderr = run_lint(
      {
        'app/avo/ai/client.rb' => "class Avo::Ai::Client\nend\n",
        'app/ai.rb' => "module Ai\nend\n",
        'app/avo/widget.rb' => "module Avo\n  class Widget\n    # @rbs () -> Ai\n    def client = nil\n  end\nend\n"
      }
    )

    expect(status).to eq(1)
    expect(stderr).to include('`Ai` resolves to Avo::Ai — anchor it as ::Ai')
  end
end
