require_relative 'emit'
require_relative 'lint_boundaries'
require_relative 'lint_constant_access'
require_relative 'lint_inline'
require_relative 'lint_shadowed_types'
require_relative 'output_plan'
require_relative 'project'
require_relative 'project_types'
require_relative 'rbs_collection'
require_relative 'signature_kinds'
require_relative 'source_files'

module SteepKit
  # Stop at the first failed stage. Boundaries scan their own sources;
  # the remaining source checks share analyses of signature_paths.
  class Check
    def initialize(config:, stdout: $stdout, stderr: $stderr)
      @config = config
      @stdout = stdout
      @stderr = stderr
    end

    def run
      RbsCollection.new(root: @config.root, stdout: @stdout).run if checks.rbs_collection

      return 1 if boundaries_enabled? && !boundaries_pass?
      return 0 unless source_checks_enabled?

      run_source_checks(load_analyses)
    end

    private

    def run_source_checks(analyses)
      return 1 if checks.lint_inline && !lint_passes?(analyses)
      return 1 if checks.lint_shadowed_types && !shadowed_types_pass?(analyses)
      return 1 if checks.lint_constant_access && !constant_access_passes?(analyses)
      return 1 if checks.projected_freshness && !projected_fresh?(analyses)
      return 1 if checks.projected_freshness && @config.emit_path && !emitted_fresh?(analyses)

      0
    end

    def load_analyses
      SourceFiles.new(root: @config.root, exclude: @config.exclude_patterns).analyses(@config.signature_paths)
    end

    def boundaries_enabled?
      @config.boundaries && checks.lint_boundaries
    end

    def boundaries_pass?
      LintBoundaries.new(config: @config, stdout: @stdout, stderr: @stderr).run.zero?
    end

    def checks
      @config.checks
    end

    def source_checks_enabled?
      checks.lint_inline || checks.lint_shadowed_types || checks.lint_constant_access || checks.projected_freshness
    end

    def signature_kinds
      @signature_kinds ||= SignatureKinds.new(
        root: @config.root,
        projected_root: @config.projected_root,
        exclude: [@config.emit_path].compact
      ).call
    end

    def lint_passes?(analyses)
      LintInline.new(stdout: @stdout, stderr: @stderr).run(analyses).zero?
    end

    def shadowed_types_pass?(analyses)
      LintShadowedTypes.new(signature_kinds:, stdout: @stdout, stderr: @stderr).run(analyses).zero?
    end

    def constant_access_passes?(analyses)
      LintConstantAccess.new(config: @config, stdout: @stdout, stderr: @stderr).run(analyses).zero?
    end

    def projected_fresh?(analyses)
      project = Project.new(analyses, signature_kinds:)
      ProjectTypes.new(config: @config).call(check: true, project:)

      @stdout.puts("#{@config.projected_root}: up to date")
      true
    rescue OutputPlan::StaleError => e
      @stderr.puts(e.message)
      @stderr.puts('  run `steep-kit generate` and commit the changes')
      false
    end

    def emitted_fresh?(analyses)
      Emit.new(
        config: @config,
        stdout: @stdout,
        stderr: @stderr
      ).fresh?(analyses:, signature_kinds:)
    end
  end
end
