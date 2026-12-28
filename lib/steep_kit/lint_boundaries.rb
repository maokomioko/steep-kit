require_relative 'boundaries'

module SteepKit
  # Package boundary gate: every constant a file mentions that another package owns must be a declared dependency,
  # public, and visible. Exits non-zero on any configuration, manifest, syntax or boundary problem.
  class LintBoundaries
    def initialize(config:, stdout: $stdout, stderr: $stderr)
      @config = config
      @stdout = stdout
      @stderr = stderr
    end

    def run
      analysis = Boundaries.analyze(@config)
      return report_errors(analysis.errors) if analysis.errors.any?
      return report_violations(analysis.violations) if analysis.violations.any?

      @stdout.puts(
        "lint-boundaries: #{analysis.cross_package_references.size} cross-package references respect the boundaries of #{analysis.packages.names.size} packages"
      )
      0
    end

    private

    def report_errors(errors)
      report("#{errors.size} error(s)", errors)
    end

    def report_violations(violations)
      report("#{violations.size} violation(s)", violations.map(&:message))
    end

    def report(heading, lines)
      @stderr.puts("lint-boundaries: #{heading}:")
      lines.each { |line| @stderr.puts("  #{line}") }
      1
    end
  end
end
