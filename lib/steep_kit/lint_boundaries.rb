require_relative 'boundaries'

module SteepKit
  # Report analysis errors before judging references. Packages declare dependencies;
  # the host needs no manifest but must still respect privacy and visibility.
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
